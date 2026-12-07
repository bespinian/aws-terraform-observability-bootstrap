from datetime import UTC, datetime

from pydantic import BaseModel

from coffeeshop_order.models.OrderInput import OrderInput


class Order(BaseModel):
    id: str
    type: str
    size: str
    created_at: datetime

    @classmethod
    def from_input(cls, order_input: OrderInput, *, order_id: str) -> "Order":
        return cls(
            id=order_id,
            type=order_input.type,
            size=order_input.size,
            created_at=datetime.now(UTC),
        )

    def to_message_body(self) -> str:
        # what we send as SQS message body
        return self.model_dump_json()
