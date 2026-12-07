import logging

from coffeeshop_barista.models import Order

logger = logging.getLogger(__name__)


def process_order_task(order: Order) -> None:
    """Process the order - log that we received it and started processing.

    Args:
        order: The order to process
    """
    logger.info(
        f"Order received: {order.type} ({order.size})",
        extra={
            "order_id": order.id,
            "order_type": order.type,
            "order_size": order.size,
        },
    )

    logger.info(
        f"Processing started for order {order.id}",
        extra={
            "order_id": order.id,
            "status": "processing",
        },
    )
