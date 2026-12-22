import httpx

from vaalikone.core.config import get_settings


def _ollama_model(model: str) -> str:
    if not model.startswith("ollama/"):
        raise ValueError(f"Tuntematon upotusmalli {model!r}: vain ollama/-mallit ovat tuettuja.")
    return model.removeprefix("ollama/")


async def get_embedding(text: str, model: str = "ollama/bge-m3") -> list[float]:
    """Get embedding vector for a single text."""
    return await _ollama_embed(text, _ollama_model(model))


async def get_embeddings_batch(texts: list[str], model: str = "ollama/bge-m3") -> list[list[float]]:
    """Get embeddings for a batch of texts, one Ollama call per text."""
    name = _ollama_model(model)
    return [await _ollama_embed(t, name) for t in texts]


class _ContextTooLongError(Exception):
    pass


async def _ollama_embed(text: str, model_name: str) -> list[float]:
    """Direct Ollama API call for embeddings.

    Jos teksti ylittää mallin kontekstin (esim. saamenkielinen teksti tokenisoituu
    hyvin tiheästi), se jaetaan kahtia ja puolikkaiden upotukset keskiarvoistetaan.
    """
    # Truncate very long texts to ~2000 words to avoid OOM
    words = text.split()
    if len(words) > 2000:
        text = " ".join(words[:2000])
    try:
        return await _ollama_embed_once(text, model_name)
    except _ContextTooLongError:
        words = text.split()
        if len(words) < 2:
            raise
        mid = len(words) // 2
        left = await _ollama_embed(" ".join(words[:mid]), model_name)
        right = await _ollama_embed(" ".join(words[mid:]), model_name)
        return [(a + b) / 2 for a, b in zip(left, right)]


async def _ollama_embed_once(text: str, model_name: str) -> list[float]:
    import asyncio

    base_url = get_settings().OLLAMA_BASE_URL.rstrip("/")
    async with httpx.AsyncClient(timeout=120) as client:
        for attempt in range(3):
            try:
                resp = await client.post(
                    f"{base_url}/api/embeddings",
                    json={"model": model_name, "prompt": text},
                )
                if resp.status_code == 500 and "context length" in resp.text:
                    raise _ContextTooLongError(resp.text)
                resp.raise_for_status()
                return resp.json()["embedding"]
            except (httpx.HTTPStatusError, httpx.ConnectError):
                if attempt < 2:
                    await asyncio.sleep(2)
                    continue
                raise
