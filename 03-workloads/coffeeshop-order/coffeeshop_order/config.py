import os
from dataclasses import dataclass
from functools import lru_cache
from typing import TYPE_CHECKING

import boto3

if TYPE_CHECKING:
    from mypy_boto3_sqs.client import SQSClient


@dataclass(frozen=True)
class Config:
    order_queue_url: str
    service_name: str

    @staticmethod
    def from_env() -> "Config":
        """Load configuration from environment variables."""
        queue_url = os.environ["ORDER_QUEUE_URL"]
        service_name = os.getenv("SERVICE_NAME", "coffeeshop-order")
        return Config(
            order_queue_url=queue_url,
            service_name=service_name,
        )


@lru_cache(maxsize=1)
def get_config() -> Config:
    """Get the singleton config instance (lazy-loaded and cached).

    The config is loaded from environment variables only when first accessed,
    not at import time. This makes testing easier and allows env vars to be
    set in test fixtures before config is loaded.
    """
    return Config.from_env()


@lru_cache(maxsize=1)
def get_sqs_client() -> "SQSClient":
    """Get the singleton SQS client (lazy-loaded and cached).

    The client is created only when first accessed, not at import time.
    Lambda containers will reuse the same client across invocations.
    """
    return boto3.client("sqs")
