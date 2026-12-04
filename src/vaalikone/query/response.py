import litellm

from vaalikone.core.config import ensure_llm_env, get_settings, llm_api_base

ensure_llm_env()


def _llm_kwargs(model: str) -> dict:
    """Yhteiset LLM-parametrit: vastauksen pituusraja ja Ollaman kontekstiikkuna.

    Ilman num_ctx:ää Ollama katkaisee kehotteen 2048 tokeniin hiljaa, jolloin
    malli ei näe kärkilähteitä (konteksti alkaa niistä)."""
    settings = get_settings()
    kwargs = {"api_base": llm_api_base(), "max_tokens": settings.LLM_MAX_TOKENS}
    if model.startswith("ollama/"):
        kwargs["num_ctx"] = settings.OLLAMA_NUM_CTX
    return kwargs


async def generate_response(
    question: str,
    context: list[dict],
    model: str = "gpt-4o",
) -> dict:
    """Generate a response using retrieved context and LLM.
    Returns {"text": str, "cost": float, "tokens": dict}."""

    context_text = "\n\n".join(
        f"[{c.get('party', '?')}] {c.get('title', 'Untitled')}:\n"
        f"{c.get('snippet') or c.get('chunk_text', '')}"
        for c in context
    )

    messages = [
        {
            "role": "system",
            "content": (
                "Olet suomalaisen politiikan asiantuntija. Vastaa käyttäjän kysymyksiin "
                "annetun kontekstin perusteella. Viittaa aina lähteisiin (puolue ja dokumentti). "
                "Jos kontekstista ei löydy vastausta, kerro se rehellisesti. Vastaa suomeksi."
            ),
        },
        {
            "role": "user",
            "content": f"Konteksti:\n{context_text}\n\nKysymys: {question}",
        },
    ]

    response = await litellm.acompletion(model=model, messages=messages, **_llm_kwargs(model))

    # Extract cost info
    usage = response.usage
    prompt_tokens = usage.prompt_tokens if usage else 0
    completion_tokens = usage.completion_tokens if usage else 0
    total_tokens = usage.total_tokens if usage else 0

    # Calculate cost using litellm's cost tracking
    try:
        cost = litellm.completion_cost(completion_response=response)
    except Exception:
        cost = 0.0

    return {
        "text": response.choices[0].message.content,
        "cost": round(cost, 6),
        "tokens": {
            "prompt": prompt_tokens,
            "completion": completion_tokens,
            "total": total_tokens,
        },
    }


def _build_messages(question: str, context: list[dict]) -> list[dict]:
    context_text = "\n\n".join(
        f"[{c.get('party', '?')}] {c.get('title', 'Untitled')}:\n"
        f"{c.get('snippet') or c.get('chunk_text', '')}"
        for c in context
    )
    return [
        {
            "role": "system",
            "content": (
                "Olet suomalaisen politiikan asiantuntija. Vastaa käyttäjän kysymyksiin "
                "annetun kontekstin perusteella. Viittaa aina lähteisiin (puolue ja dokumentti). "
                "Jos kontekstista ei löydy vastausta, kerro se rehellisesti. Vastaa suomeksi."
            ),
        },
        {
            "role": "user",
            "content": f"Konteksti:\n{context_text}\n\nKysymys: {question}",
        },
    ]


async def stream_response(question: str, context: list[dict], model: str = "gpt-4o"):
    """Stream an LLM response chunk by chunk.

    Yields dicts: {"type": "chunk", "text": str} ... then a final
    {"type": "done", "sources": [...]} event.
    """
    messages = _build_messages(question, context)
    full_text = ""
    stream = await litellm.acompletion(
        model=model, messages=messages, stream=True, **_llm_kwargs(model)
    )
    async for chunk in stream:
        delta = chunk.choices[0].delta.content if chunk.choices else None
        if delta:
            full_text += delta
            yield {"type": "chunk", "text": delta}
    yield {"type": "done", "answer": full_text, "model": model}
