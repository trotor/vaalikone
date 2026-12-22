from functools import lru_cache

from pydantic_settings import BaseSettings


class Settings(BaseSettings):
    # Oletus: paikallinen SQLite-tiedosto (ei Dockeria tarvita).
    # PostgreSQL vaihtoehtona: postgresql+asyncpg://vaalikone:vaalikone@localhost:5435/vaalikone
    DATABASE_URL: str = "sqlite+aiosqlite:///./vaalikone.db"
    REDIS_URL: str = "redis://localhost:6382/0"

    # Ollamaa käytetään vain upotuksiin (semanttinen haku), ei tekstin tuottamiseen
    OLLAMA_BASE_URL: str = "http://localhost:11434"
    DEFAULT_EMBED_MODEL: str = "ollama/bge-m3"

    # If set, all /api/v1/* endpoints require the "X-API-Key" header with this value.
    VAALIKONE_API_KEY: str | None = None

    # MCP:n ingest_url kirjoittaa suoraan jaettuun kantaan: oletuksena pois päältä
    MCP_ALLOW_INGEST: bool = False

    # Eduskunnan avoimen datan osoitteet (vanha avoindata.eduskunta.fi siirtyy
    # uuteen palveluun vuoden 2027 alusta — vaihda tänne uusi osoite)
    EDUSKUNTA_API_URL: str = "https://avoindata.eduskunta.fi"
    EDUSKUNTA_SEARCH_URL: str = "https://api.eduskunta.fi"

    KEYCLOAK_ENABLED: bool = False
    KEYCLOAK_URL: str = "http://localhost:8083"

    model_config = {"env_file": ".env", "extra": "ignore"}


@lru_cache
def get_settings() -> Settings:
    return Settings()
