"""Upotusputken mallikohtaisuus ilman tietokantaa (fake-sessio)."""

import uuid

from sqlalchemy.dialects import postgresql

from vaalikone.ingest import pipeline


def _sql(stmt) -> str:
    return str(stmt.compile(dialect=postgresql.dialect()))


class FakeSession:
    def __init__(self, rows=None):
        self.calls: list[tuple[str, object]] = []
        self._rows = rows or []

    async def execute(self, stmt):
        self.calls.append(("execute", stmt))
        rows = self._rows

        class _Result:
            def all(self):
                return rows

        return _Result()

    def add(self, obj):
        self.calls.append(("add", obj))

    def add_all(self, objs):
        self.calls.append(("add_all", list(objs)))

    async def commit(self):
        self.calls.append(("commit", None))


async def _fake_embeddings(texts, model):
    return [[0.1, 0.2] for _ in texts]


async def test_process_document_force_deletes_same_model_before_insert(monkeypatch):
    monkeypatch.setattr(pipeline, "get_embeddings_batch", _fake_embeddings)
    session = FakeSession()
    doc_id = uuid.uuid4()
    text = " ".join(f"sana{i}" for i in range(30))

    n = await pipeline.process_document(
        session, doc_id, text, embed_model="ollama/bge-m3",
        chunk_size=10, overlap=0, replace_existing=True,
    )

    assert n == 3
    kinds = [k for k, _ in session.calls]
    assert kinds == ["execute", "add_all", "commit"]
    delete_sql = _sql(session.calls[0][1])
    assert delete_sql.startswith("DELETE FROM embeddings")
    assert "embeddings.document_id" in delete_sql
    assert "embeddings.model_name" in delete_sql
    rows = session.calls[1][1]
    assert {r.model_name for r in rows} == {"ollama/bge-m3"}


async def test_process_document_default_does_not_delete(monkeypatch):
    monkeypatch.setattr(pipeline, "get_embeddings_batch", _fake_embeddings)
    session = FakeSession()
    await pipeline.process_document(session, uuid.uuid4(), "a b c", embed_model="m")
    assert [k for k, _ in session.calls] == ["add_all", "commit"]


async def test_process_all_documents_filters_existing_by_model(monkeypatch):
    class FakeEngine:
        async def dispose(self):
            pass

    monkeypatch.setattr(pipeline, "create_db_engine", lambda url: FakeEngine())
    session = FakeSession(rows=[])

    n_docs, n_chunks = await pipeline.process_all_documents(session, embed_model="ollama/bge-m3")

    assert (n_docs, n_chunks) == (0, 0)
    query_sql = _sql(session.calls[0][1])
    assert "NOT (EXISTS" in query_sql
    assert "embeddings.model_name" in query_sql
