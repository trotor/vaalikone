"""SQLite-tekstihaku: luonnollisen kielen kysymykset (useita sanoja) löytävät dokumentit."""
import pytest

from vaalikone.models.document import ContentType, Document
from vaalikone.models.party import Party
from vaalikone.models.source import Source, SourceStatus, SourceType
from vaalikone.query import pipeline
from vaalikone.query.hybrid_search import search_terms, text_search


@pytest.fixture
async def docs(db_session):
    from sqlalchemy import select

    if (await db_session.execute(select(Party).where(Party.abbreviation == "TRM"))).first():
        return  # kanta on istuntokohtainen: lisätään vain kerran
    party = Party(name="Termipuolue", abbreviation="TRM")
    db_session.add(party)
    await db_session.flush()
    rows = [
        ("TRM vaihtoehtobudjetti 2027",
         "Palauttaisimme työttömyysturvan suojaosan ja lisäisimme rahaa hyvinvointialueille. "
         "Vaihtoehtobudjetti vuodelle 2027 velkaantuu hallitusta vähemmän."),
        ("TRM metsäohjelma", "Metsien hiilinielut on turvattava. Hakkuita vähennetään."),
    ]
    for title, text in rows:
        src = Source(source_type=SourceType.MANUAL, url=f"https://example.com/{title}",
                     title=title, status=SourceStatus.INDEXED)
        db_session.add(src)
        await db_session.flush()
        db_session.add(Document(source_id=src.id, party_id=party.id, title=title,
                                content_text=text, content_type=ContentType.VARJOBUDJETTI,
                                language="fi"))
    await db_session.commit()


def test_search_terms_drops_stopwords_and_stems():
    terms = search_terms("Mitä SDP esittää vaihtoehtobudjetissa 2027 työttömyysturvan suojaosasta?")
    assert "mitä" not in terms
    assert "sdp" in terms and "2027" in terms
    assert any("vaihtoehtobudjetti".startswith(t) for t in terms if t.startswith("vaihto"))
    assert any("suojaosan".startswith(t) for t in terms if t.startswith("suoja"))


def test_search_terms_keeps_uppercase_acronyms():
    assert "eu" in search_terms("Mitä PS sanoo EU:sta?")


async def test_question_finds_document(docs, db_session):
    results = await text_search(
        db_session, "Mitä vaihtoehtobudjetissa 2027 esitetään työttömyysturvan suojaosasta?",
        party_filter="TRM",
    )
    assert results, "kysymyksen pitää löytää dokumentti termeittäin"
    assert results[0]["title"] == "TRM vaihtoehtobudjetti 2027"
    assert results[0]["snippet"]


async def test_title_counts_as_match(docs, db_session):
    results = await text_search(db_session, "TRM metsäohjelma hiilinielut", party_filter="TRM")
    assert results and results[0]["title"] == "TRM metsäohjelma"


async def test_single_word_unchanged(docs, db_session):
    results = await text_search(db_session, "hakkuita", party_filter="TRM")
    assert [r["title"] for r in results] == ["TRM metsäohjelma"]


async def test_retrieve_fills_limit_with_distinct_documents(monkeypatch):
    """Semanttinen haku palauttaa monta palaa samasta dokumentista: retrieve hakee
    ylimääräisiä paloja, jotta tuloksia on `limit` eri dokumenttia."""
    chunks = [{"document_id": f"d{i // 3}", "title": f"doc {i // 3}", "chunk_text": "x"}
              for i in range(60)]

    async def fake_text_search(session, q, limit, party_filter=None):
        return []

    async def fake_semantic(session, vec, limit, party_filter=None, embed_model=None):
        return chunks[:limit]

    async def fake_embedding(q, model=None):
        return [0.0]

    monkeypatch.setattr(pipeline, "text_search", fake_text_search)
    monkeypatch.setattr(pipeline, "semantic_search", fake_semantic)
    monkeypatch.setattr(pipeline, "get_embedding", fake_embedding)
    results = await pipeline.retrieve(None, "kysymys", use_semantic=True, limit=5)
    assert len(results) == 5
    assert len({r["document_id"] for r in results}) == 5
