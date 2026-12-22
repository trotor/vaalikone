"""Täysistuntoäänestysten haku aiheen perusteella (MCP ``party_votes``).

1. Tekstiosumat äänestysten otsikoista, asioista ja asiakirjatunnuksista
   (tarkka: "HE 315/2022", "Pohjois-Atlantin").
2. Jos tekstiosumia ei ole: semanttinen haku asiakohtaisista AANESTYS-dokumenteista
   (``ingest vote-documents``), jolloin "Nato" löytää Pohjois-Atlantin liittoa
   koskevat äänestykset. Dokumentin ``metadata.voting_ids`` johtaa takaisin ``votings``-riveihin.

Semanttisessa haussa verrataan vain dokumentin ensimmäistä pätkää (otsikko + alku):
myöhemmät pätkät ovat lähes pelkkiä ryhmien lukurivejä, jotka muistuttavat toisiaan ja
osuvat mihin tahansa lyhyeen hakuun. Mukaan otetaan asiat, joiden samankaltaisuus on
``RELATIVE_MARGIN``:n sisällä parhaasta.
"""

from dataclasses import dataclass

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from vaalikone.models.document import ContentType, Document
from vaalikone.models.voting import Voting

DEFAULT_EMBED_MODEL = "ollama/bge-m3"
SEMANTIC_CANDIDATES = 30  # asioita (ensimmäisiä pätkiä), joista valitaan
RELATIVE_MARGIN = 0.04


@dataclass
class VotingHit:
    voting: Voting
    match: str  # "teksti" | "semanttinen"
    similarity: float | None = None


def is_final_vote(voting: Voting) -> bool:
    """Äänestys koko esityksen hyväksymisestä (ei lausuma- tai muutosehdotuksesta)."""
    title = (voting.title or "").lower()
    return "hyväksymi" in title and "hylkäämi" in title


def pick_votings(votings: list[Voting], per_matter: int) -> list[Voting]:
    """Asian tärkeimmät äänestykset: ensin hyväksyminen/hylkääminen, sitten uusimmat."""
    return sorted(votings, key=lambda v: not is_final_vote(v))[:per_matter]


async def find_votings(
    session: AsyncSession,
    text: str,
    limit: int = 10,
    per_matter: int = 3,
    embed_model: str = DEFAULT_EMBED_MODEL,
) -> list[VotingHit]:
    """Tekstiosumat, tai jos niitä ei ole, semanttisesti lähimmät asiat. Kustakin asiasta
    ``per_matter`` äänestystä, hyväksymisäänestykset ensin.
    Ilman embedding-palvelua vain tekstiosumat."""
    from vaalikone.query.hybrid_search import escape_ilike

    pattern = f"%{escape_ilike(text)}%"
    exact = (await session.execute(
        select(Voting)
        .where(
            Voting.item_title.ilike(pattern, escape="\\")
            | Voting.title.ilike(pattern, escape="\\")
            | Voting.document_ref.ilike(pattern, escape="\\")
        )
        .where(Voting.cancelled.is_(False))
        .order_by(Voting.voted_at.desc().nullslast(), Voting.number.desc())
        .limit(500)
    )).scalars().all()
    matters: dict[tuple, list[Voting]] = {}
    for v in exact:
        matters.setdefault((v.document_ref, v.item_title), []).append(v)
    hits = [VotingHit(v, "teksti") for vs in matters.values() for v in pick_votings(vs, per_matter)]
    if hits:  # tarkat osumat riittävät; semanttinen täyttö toisi vain sivuosumia
        return hits[:limit]

    try:
        from vaalikone.ingest.embedder import get_embedding
        from vaalikone.query.hybrid_search import semantic_search

        vec = await get_embedding(text, model=embed_model)
        chunks = await semantic_search(
            session, vec, limit=SEMANTIC_CANDIDATES, embed_model=embed_model,
            content_type=ContentType.AANESTYS, chunk_index=0,
        )
    except Exception:
        return hits  # ei Ollamaa / embeddingejä: pelkät tekstiosumat

    best: dict[str, float] = {}  # document_id -> samankaltaisuus, järjestys säilyy
    top = chunks[0]["similarity"] if chunks else 0.0
    for c in chunks:
        if c["similarity"] >= top - RELATIVE_MARGIN:
            best.setdefault(c["document_id"], c["similarity"])
    if not best:
        return hits
    import uuid

    metas = dict((await session.execute(
        select(Document.id, Document.metadata_)
        .where(Document.id.in_([uuid.UUID(d) for d in best]))
    )).all())
    matter_ids = [
        (list(reversed((metas.get(uuid.UUID(d)) or {}).get("voting_ids") or [])), sim)
        for d, sim in best.items()
    ]
    rows = {v.voting_id: v for v in (await session.execute(
        select(Voting)
        .where(Voting.voting_id.in_([vid for ids, _ in matter_ids for vid in ids]))
        .where(Voting.cancelled.is_(False))
    )).scalars()}
    for ids, sim in matter_ids:
        votings = [rows[vid] for vid in ids if vid in rows]
        hits += [VotingHit(v, "semanttinen", sim) for v in pick_votings(votings, per_matter)]
    return hits[:limit]
