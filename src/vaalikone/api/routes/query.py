from fastapi import APIRouter, Depends, Query
from sqlalchemy.ext.asyncio import AsyncSession

from vaalikone.api.deps import get_db
from vaalikone.query.hybrid_search import text_search

router = APIRouter(prefix="/api/v1", tags=["query"])

MAX_QUERY_CHARS = 300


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
