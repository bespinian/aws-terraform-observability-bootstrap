import logging

from coffeeshop_order.models import OrderInput
from coffeeshop_order.models.Order import Order
from coffeeshop_order.tasks.create_order_task import create_order
from coffeeshop_order.tasks.send_order_to_queue_task import send_order_to_queue

logger = logging.getLogger(__name__)


def process_order(order_input: OrderInput) -> Order:
    """Process an order: validate, create, and send to queue.

    Args:
        order_input: Order input data

    Returns:
        Created Order object
    """
    order = create_order(order_input)
    send_order_to_queue(order)

    return order
