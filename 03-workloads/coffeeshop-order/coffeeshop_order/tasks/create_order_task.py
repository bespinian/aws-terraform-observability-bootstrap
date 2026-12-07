import logging
import uuid

from coffeeshop_order.models import OrderInput
from coffeeshop_order.models.Order import Order

logger = logging.getLogger(__name__)


def create_order(order_input: OrderInput) -> Order:
    order_id = str(uuid.uuid4())
    return Order.from_input(order_input, order_id=order_id)
