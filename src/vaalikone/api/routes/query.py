import json
import logging
import time
from datetime import UTC, datetime, timedelta

import httpx
from fastapi import APIRouter, Depends, HTTPException, Query
from fastapi.responses import StreamingResponse
from pydantic import BaseModel, Field
from sqlalchemy import delete, func, select
from sqlalchemy.ext.asyncio import AsyncSession

from vaalikone.api.deps import get_db
from vaalikone.core.config import get_settings, is_read_only
from vaalikone.models.query_log import QueryLog
from vaalikone.query.hybrid_search import text_search
from vaalikone.query.pipeline import query as run_query
from vaalikone.query.pipeline import retrieve
from vaalikone.query.response import stream_response

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/api/v1", tags=["query"])

TEXT_ONLY_MODEL = "__text_only__"
MAX_QUESTION_CHARS = 1000
MAX_QUERY_CHARS = 300


async def purge_query_log(db: AsyncSession) -> int:
    """Poista säilytysajan (QUERY_LOG_RETENTION_DAYS) ylittäneet lokirivit.

    0 = lokia ei pidetä: kaikki rivit poistetaan."""
    days = get_settings().QUERY_LOG_RETENTION_DAYS
    stmt = delete(QueryLog)
    if days > 0:
        stmt = stmt.where(QueryLog.created_at < datetime.now(UTC) - timedelta(days=days))
    result = await db.execute(stmt)
    await db.commit()
    return result.rowcount or 0


async def _log_query(
    db: AsyncSession, question: str, answer: str, model: str, tokens: int | None = None
) -> None:
    """Tallenna kysely lokiin ja poista säilytysajan ylittäneet rivit (tietosuoja).

    Ei mitään, jos loki on pois päältä (QUERY_LOG_RETENTION_DAYS=0) tai read-only."""
    days = get_settings().QUERY_LOG_RETENTION_DAYS
    if days <= 0 or is_read_only():
        return
    try:
        db.add(QueryLog(query_text=question, response_text=(answer or "")[:2000],
                        model_used=model, tokens_used=tokens))
        await purge_query_log(db)
    except Exception:
        logger.warning("Kyselylokin kirjoitus epäonnistui", exc_info=True)
        await db.rollback()


async def _text_only(db: AsyncSession, request: "ChatRequest") -> tuple[str, list[dict]]:
    """Hakuosumat ilman LLM:ää (sama hybridihaku kuin chatissa)."""
    results = await retrieve(
        db, request.question, party_filter=request.party, use_semantic=request.use_semantic,
    )
    answer = "\n\n".join(
        f"[{r.get('party') or '?'}] {r.get('title') or ''}\n"
        f"{(r.get('snippet') or r.get('chunk_text') or '')[:300]}"
        for r in results
    ) if results else "Ei hakutuloksia."
    sources = [
        {"party": r.get("party"), "title": r.get("title"), "url": r.get("source_url")}
        for r in results
    ]
    return answer, sources


def _check_model_allowed(model: str) -> str:
    """Validate the requested chat model against the configured allowlist.

    In read-only mode only __text_only__ is allowed (no LLM calls at all)."""
    settings = get_settings()
    if is_read_only():
        if model.strip() not in ("", TEXT_ONLY_MODEL):
            raise HTTPException(
                status_code=403,
                detail=(
                    "Read-only mode: LLM-kutsut eivät ole käytössä ilman API-avainta. "
                    "Käytä mallia __text_only__ (pelkkä haku lähteineen)."
                ),
            )
        return TEXT_ONLY_MODEL
    model = model.strip() if model else settings.DEFAULT_LLM_MODEL
    if not model:
        model = settings.DEFAULT_LLM_MODEL
    allowed = settings.allowed_chat_models
    if model not in allowed:
        raise HTTPException(
            status_code=400,
            detail=f"Model {model!r} not allowed. Allowed models: {allowed}",
        )
    return model


@router.get("/search")
async def search_documents(
    q: str = Query(..., min_length=1, max_length=MAX_QUERY_CHARS, description="Search query"),
    party: str | None = Query(None, description="Filter by party abbreviation"),
    limit: int = Query(10, ge=1, le=50),
    db: AsyncSession = Depends(get_db),
):
    results = await text_search(db, q, limit=limit, party_filter=party)
    return {"query": q, "results": results, "count": len(results)}


@router.get("/compare")
async def compare_parties(
    q: str = Query(..., min_length=1, max_length=MAX_QUERY_CHARS,
                   description="Topic to compare (e.g. 'metsäpolitiikka')"),
    limit_per_party: int = Query(3, ge=1, le=10),
    db: AsyncSession = Depends(get_db),
):
    """LLM-free party comparison: top source excerpts per party, straight from the DB.

    Returns {party: [{title, snippet, source_url, relevance, content_type}]}.
    No language model involved — pure retrieval, no hallucination risk.
    """
    results = await text_search(db, q, limit=limit_per_party * 20)
    by_party: dict[str, list[dict]] = {}
    for r in results:
        by_party.setdefault(r.get("party") or "muu", []).append(r)
    # Keep top N per party, sort parties by best relevance
    parties = {
        p: sorted(items, key=lambda x: x.get("relevance") or 0, reverse=True)[:limit_per_party]
        for p, items in by_party.items()
    }
    parties = dict(
        sorted(
            parties.items(),
            key=lambda kv: max((x.get("relevance") or 0) for x in kv[1]),
            reverse=True,
        )
    )
    return {"query": q, "parties": parties, "party_count": len(parties)}


class ChatRequest(BaseModel):
    question: str = Field(..., min_length=1, max_length=MAX_QUESTION_CHARS)
    party: str | None = Field(None, max_length=20)
    model: str = Field("", max_length=100)
    use_semantic: bool = True


@router.post("/chat")
async def chat(request: ChatRequest, db: AsyncSession = Depends(get_db)):
    model = _check_model_allowed(request.model)
    if model == TEXT_ONLY_MODEL:
        # Text-only mode — return search results without LLM
        answer, sources = await _text_only(db, request)
        return {"answer": answer, "sources": sources, "model": "text-only"}
    try:
        result = await run_query(
            db,
            question=request.question,
            model=model,
            party_filter=request.party,
            use_semantic=request.use_semantic,
        )
    except HTTPException:
        raise
    except Exception as e:
        # Yksityiskohdat vain palvelimen lokiin (voivat sisältää osoitteita/avaimen osia)
        logger.exception("LLM-kutsu epäonnistui (malli %r)", model)
        raise HTTPException(
            status_code=502,
            detail=(
                f"LLM-kutsu epäonnistui (malli {model!r}, {type(e).__name__}). "
                "Tarkista palvelimen loki tai käytä __text_only__."
            ),
        ) from e

    await _log_query(db, request.question, result.get("answer") or "", model,
                     (result.get("tokens") or {}).get("total"))
    return result


@router.post("/chat/stream")
async def chat_stream(request: ChatRequest, db: AsyncSession = Depends(get_db)):
    """Chat with SSE streaming: emits chunk events, then a done event with sources."""
    model = _check_model_allowed(request.model)

    async def event_generator():
        if model == TEXT_ONLY_MODEL:
            answer, sources = await _text_only(db, request)
            yield f"data: {json.dumps({'type': 'chunk', 'text': answer}, ensure_ascii=False)}\n\n"
            done = {"type": "done", "answer": answer, "model": "text-only", "sources": sources}
            yield f"data: {json.dumps(done, ensure_ascii=False)}\n\n"
            return

        results = await retrieve(
            db,
            request.question,
            party_filter=request.party,
            use_semantic=request.use_semantic,
        )
        if not results:
            done = {
                "type": "done",
                "answer": "Valitettavasti en löytänyt tietokannasta vastausta kysymykseesi.",
                "model": model, "sources": [],
            }
            yield f"data: {json.dumps(done, ensure_ascii=False)}\n\n"
            return

        from vaalikone.query.pipeline import build_sources
        full_answer = ""
        try:
            stream = stream_response(request.question, results, model=model)
            async for event in stream:
                if event["type"] == "chunk":
                    full_answer += event["text"]
                else:
                    event["sources"] = build_sources(results)
                yield f"data: {json.dumps(event, ensure_ascii=False)}\n\n"
        except Exception as e:
            logger.exception("LLM-striimaus epäonnistui (malli %r)", model)
            err = {
                "type": "error",
                "detail": f"LLM-kutsu epäonnistui ({model!r}, {type(e).__name__}).",
            }
            yield f"data: {json.dumps(err, ensure_ascii=False)}\n\n"
            return

        await _log_query(db, request.question, full_answer, model)

    return StreamingResponse(event_generator(), media_type="text/event-stream")


class SuggestRequest(BaseModel):
    question: str = Field(..., max_length=MAX_QUESTION_CHARS)
    answer: str = Field(..., max_length=20000)


# Pre-generated random question pool (filled lazily)
_random_question_pool: list[str] = []
_POOL_RETRY_SECONDS = 600
_pool_last_fill = 0.0  # epäonnistunutta täyttöä ei yritetä joka pyynnöllä uudelleen


async def _fill_random_pool(db: AsyncSession, count: int = 10):
    """Generate random questions from document chunks using a cheap model."""

    import litellm

    from vaalikone.core.config import ensure_llm_env
    from vaalikone.models.document import Document
    from vaalikone.models.embedding import Embedding
    from vaalikone.models.party import Party

    ensure_llm_env()

    result = await db.execute(
        select(Embedding.chunk_text, Document.title, Party.abbreviation)
        .join(Document, Embedding.document_id == Document.id)
        .outerjoin(Party, Document.party_id == Party.id)
        .order_by(func.random())
        .limit(count)
    )
    chunks = result.all()

    for chunk_text, title, party in chunks:
        try:
            resp = await litellm.acompletion(
                model=get_settings().CHEAP_LLM_MODEL,
                messages=[{
                    "role": "user",
                    "content": (
                        f"Puolue: {party or '?'}, dokumentti: {title or ''}\n"
                        f"Teksti: {chunk_text[:400]}\n\n"
                        "Keksi 1 lyhyt kiinnostava kysymys suomalaisesta politiikasta "
                        "taman perusteella. Palauta VAIN kysymys."
                    ),
                }],
                max_tokens=50,
            )
            q = (resp.choices[0].message.content or "").strip().strip('"')
            if q and 10 < len(q) < 150 and "?" in q:
                _random_question_pool.append(q)
        except Exception:
            pass


@router.post("/suggest")
async def suggest_followups(request: SuggestRequest, db: AsyncSession = Depends(get_db)):
    """Return follow-up suggestions: 2 contextual + 1 random from pool."""
    import random

    import litellm

    from vaalikone.core.config import ensure_llm_env

    global _pool_last_fill
    if is_read_only():
        return {"suggestions": []}  # ei LLM-kutsuja read-only-tilassa
    ensure_llm_env()

    # Fill pool if low (lazy; at most every _POOL_RETRY_SECONDS)
    if len(_random_question_pool) < 3 and time.monotonic() - _pool_last_fill > _POOL_RETRY_SECONDS:
        _pool_last_fill = time.monotonic()
        await _fill_random_pool(db, count=10)

    # Generate 2 contextual follow-ups
    contextual = []
    try:
        resp = await litellm.acompletion(
            model=get_settings().CHEAP_LLM_MODEL,
            messages=[
                {
                    "role": "system",
                    "content": (
                        "Generoi 2 lyhyttä jatkokysymystä suomalaisesta politiikasta edellisen "
                        "kysymyksen ja vastauksen perusteella. Palauta VAIN 2 kysymystä, "
                        "yksi per rivi, "
                        "ilman numerointia tai muuta muotoilua. Suomeksi."
                    ),
                },
                {
                    "role": "user",
                    "content": (
                        f"Kysymys: {request.question[:500]}\n"
                        f"Vastaus: {request.answer[:800]}"
                    ),
                },
            ],
            max_tokens=150,
        )
        text = resp.choices[0].message.content or ""
        contextual = [s.strip() for s in text.strip().split("\n") if s.strip()][:2]
    except Exception:
        pass

    # Pick 1 random from pool
    random_picks = []
    if _random_question_pool:
        pick = random.choice(_random_question_pool)
        random_picks = [pick]
        # Remove used question, refill if running low
        _random_question_pool.remove(pick)

    suggestions = contextual + random_picks
    return {"suggestions": suggestions[:3]}


DEFAULT_SUGGESTIONS = [
    "Mitä puolueet sanovat metsäkeskuksesta?",
    "Vertaa puolueiden veropolitiikkaa",
    "Miten puolueet suhtautuvat maahanmuuttoon?",
    "Mitä varjobudjeteissa sanotaan koulutuksesta?",
    "Mikä on liberaalipuolueen kanta ydinvoimaan?",
    "Mitä hallitusohjelmassa sanotaan terveydenhuollosta?",
    "Miten puolueet suhtautuvat NATO-jäsenyyteen?",
    "Vertaa oppositiopuolueiden vaihtoehtobudjetteja",
    "Mitä puolueet sanovat eläkejärjestelmästä?",
    "Miten puolueet haluavat kehittää perusturvaa?",
]


_SUGGESTION_TTL_SECONDS = 600
_suggestion_cache: dict = {"question": None, "at": 0.0}


@router.get("/suggestions")
async def get_suggestions(db: AsyncSession = Depends(get_db)):
    """Question suggestions: one LLM-generated question (cached) plus defaults.

    Toisten käyttäjien kysymyksiä ei näytetä (tietosuoja: kysymykset voivat paljastaa
    poliittisia mielipiteitä)."""
    import random

    from vaalikone.models.document import Document
    from vaalikone.models.embedding import Embedding
    from vaalikone.models.party import Party

    # Pick a random chunk and generate a question from it using a cheap model.
    # Cached: a GET on every page load must not trigger a paid LLM call each time.
    random_question = _suggestion_cache["question"]
    cache_stale = time.monotonic() - _suggestion_cache["at"] > _SUGGESTION_TTL_SECONDS
    if not is_read_only() and cache_stale:
        _suggestion_cache["at"] = time.monotonic()
        try:
            result = await db.execute(
                select(Embedding.chunk_text, Document.title, Party.abbreviation)
                .join(Document, Embedding.document_id == Document.id)
                .outerjoin(Party, Document.party_id == Party.id)
                .order_by(func.random())
                .limit(1)
            )
            row = result.first()
            if row:
                import litellm

                from vaalikone.core.config import ensure_llm_env

                ensure_llm_env()
                resp = await litellm.acompletion(
                    model=get_settings().CHEAP_LLM_MODEL,
                    messages=[{
                        "role": "user",
                        "content": (
                            f"Lue tama teksti puolueelta {row[2] or '?'} ({row[1] or ''}):\n"
                            f"{row[0][:500]}\n\n"
                            "Keksi 1 lyhyt, kiinnostava kysymys suomalaisesta politiikasta "
                            "taman perusteella. Palauta VAIN kysymys, ei muuta."
                        ),
                    }],
                    max_tokens=60,
                )
                q = (resp.choices[0].message.content or "").strip().strip('"')
                if q and 10 < len(q) < 200:
                    random_question = q
                    _suggestion_cache["question"] = q
        except Exception:
            logger.info("Kysymysehdotuksen generointi epäonnistui", exc_info=True)

    # Build suggestion pool
    pool = [random_question] if random_question else []

    defaults_shuffled = DEFAULT_SUGGESTIONS.copy()
    random.shuffle(defaults_shuffled)
    for d in defaults_shuffled:
        if d not in pool:
            pool.append(d)
        if len(pool) >= 6:
            break

    return {"suggestions": pool[:5]}


# Provider-osoitteet LLM-mallin etuliitteen mukaan (connectivity-tarkistus)
PROVIDER_API = {
    "mistral/": ("https://api.mistral.ai/v1", "MISTRAL_API_KEY"),
    "openai/": ("https://api.openai.com/v1", "OPENAI_API_KEY"),
    "groq/": ("https://api.groq.com/openai/v1", "GROQ_API_KEY"),
    "anthropic/": ("https://api.anthropic.com/v1", "ANTHROPIC_API_KEY"),
    "deepseek/": ("https://api.deepseek.com/v1", "DEEPSEEK_API_KEY"),
    "gemini/": ("https://generativelanguage.googleapis.com/v1beta", "GEMINI_API_KEY"),
}


@router.get("/connectivity")
async def check_connectivity():
    """Check which services are available: configured LLM provider, Ollama, internet."""
    import os

    from vaalikone.core.config import ensure_llm_env

    ensure_llm_env()
    settings = get_settings()
    model = settings.DEFAULT_LLM_MODEL
    provider_key = next((k for k in PROVIDER_API if model.startswith(k)), None)
    if provider_key is None and model.startswith("gpt-"):
        provider_key = "openai/"
    provider_name = provider_key.rstrip("/") if provider_key else "custom"

    read_only = is_read_only()
    status = {
        "provider": provider_name,
        "default_model": model,
        "allowed_models": ["__text_only__"] if read_only else settings.allowed_chat_models,
        "read_only": read_only,
        "llm": False,
        "ollama": False,
        "internet": False,
        "ollama_models": [],
    }

    # Check Ollama
    try:
        async with httpx.AsyncClient(timeout=3) as client:
            resp = await client.get(f"{settings.OLLAMA_BASE_URL.rstrip('/')}/api/tags")
            if resp.status_code == 200:
                status["ollama"] = True
                data = resp.json()
                # Filter: only text LLMs, not embedding or vision models
                skip = {"embed", "llava", "moondream", "bge", "mxbai", "nomic"}
                status["ollama_models"] = [
                    m["name"] for m in data.get("models", [])
                    if not any(s in m["name"].lower() for s in skip)
                ]
    except Exception:
        pass

    # Check the configured LLM provider (any LiteLLM provider via PROVIDER_API)
    if provider_key:
        base, key_env = PROVIDER_API[provider_key]
        try:
            async with httpx.AsyncClient(timeout=5) as client:
                resp = await client.get(
                    f"{base}/models",
                    headers={"Authorization": f"Bearer {os.environ.get(key_env, '')}"},
                )
                if resp.status_code in (200, 401):  # 401 = reachable but bad key
                    status["internet"] = True
                if resp.status_code == 200:
                    status["llm"] = True
        except Exception:
            pass
    else:
        # Local/custom model (ollama/...) — check generic internet reachability
        try:
            async with httpx.AsyncClient(timeout=5) as client:
                resp = await client.get("https://api.mistral.ai/v1/models")
                if resp.status_code in (200, 401, 404):
                    status["internet"] = True
        except Exception:
            pass

    # Ollama models are listed regardless of provider
    return status
