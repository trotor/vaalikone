import logging

from sqlalchemy.ext.asyncio import AsyncSession

from vaalikone.ingest.embedder import get_embedding
from vaalikone.query.hybrid_search import semantic_search, text_search

logger = logging.getLogger(__name__)

CHUNKS_PER_DOCUMENT = 1  # tulokseen otettavia paloja dokumenttia kohden


async def retrieve(
    session: AsyncSession,
    question: str,
    embed_model: str = "ollama/bge-m3",
    party_filter: str | None = None,
    use_semantic: bool = False,
    limit: int = 10,
) -> list[dict]:
    """Hybrid search: combine text search and semantic search, deduplicated.

    Returns a list of result dicts (document_id, title, party, source_url,
    relevance, snippet, ...).
    """
    text_results = await text_search(session, question, limit=limit, party_filter=party_filter)

    semantic_results = []
    if use_semantic:
        try:
            query_vec = await get_embedding(question, model=embed_model)
            # Haetaan paloja reilusti yli tarpeen: samasta dokumentista tulee usein
            # monta palaa, ja ne karsitaan alla dokumenttitasolle.
            semantic_results = await semantic_search(
                session, query_vec, limit=limit * 5, party_filter=party_filter,
                embed_model=embed_model,
            )
        except Exception:
            logger.warning("Semanttinen haku epäonnistui, jatketaan tekstihaulla", exc_info=True)

    # Tekstiosuman snippet on lyhyt ote ensimmäisen osuman ympäriltä (usein sisällysluettelo):
    # jos samasta dokumentista löytyi semanttinen pala, käytetään sitä kontekstina.
    # Dokumentin parhaat palat (CHUNKS_PER_DOCUMENT) yhdessä.
    chunks_by_doc: dict[str, list[str]] = {}
    for r in semantic_results:
        doc_chunks = chunks_by_doc.setdefault(r.get("document_id"), [])
        if len(doc_chunks) < CHUNKS_PER_DOCUMENT and r.get("chunk_text"):
            doc_chunks.append(r["chunk_text"])
    best_chunk = {doc: "\n…\n".join(c) for doc, c in chunks_by_doc.items()}
    semantic_results = [
        {**r, "chunk_text": best_chunk.get(r.get("document_id")) or r.get("chunk_text")}
        for r in semantic_results
    ]
    text_results = [
        {**r, "snippet": best_chunk[r.get("document_id")]}
        if best_chunk.get(r.get("document_id")) else r
        for r in text_results
    ]

    # Lomitetaan: tekstiosuma, semanttinen osuma, tekstiosuma... (dokumentti kerran)
    seen_docs = set()
    results = []
    text_iter, sem_iter = iter(text_results), iter(semantic_results)
    sources = [text_iter, sem_iter]
    while sources and len(results) < limit:
        for it in list(sources):
            for r in it:
                key = r.get("document_id")
                if key not in seen_docs:
                    seen_docs.add(key)
                    results.append(r)
                    break
            else:
                sources.remove(it)
            if len(results) >= limit:
                break
    return results
