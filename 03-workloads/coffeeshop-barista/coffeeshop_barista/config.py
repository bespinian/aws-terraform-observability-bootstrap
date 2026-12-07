import os
from dataclasses import dataclass
from functools import lru_cache


@dataclass(frozen=True)
class Config:
    service_name: str
    environment: str

    @staticmethod
    def from_env() -> "Config":
        """Load configuration from environment variables."""
        service_name = os.getenv("SERVICE_NAME", "coffeeshop-barista")
        environment = os.getenv("ENV", "dev")
        return Config(
            service_name=service_name,
            environment=environment,
        )


@lru_cache(maxsize=1)
def get_config() -> Config:
    """Get the singleton config instance (lazy-loaded and cached).

    The config is loaded from environment variables only when first accessed,
    not at import time. This makes testing easier and allows env vars to be
    set in test fixtures before config is loaded.
    """
    return Config.from_env()
