import json

from pydantic import BaseModel


class Order(BaseModel):
    """Order domain model for barista service."""

    id: str
    type: str
    size: str

    @classmethod
    def from_message_body(cls, message_body: str) -> "Order":
        """Parse Order from SQS message body JSON."""
        data = json.loads(message_body)
        return cls(**data)
