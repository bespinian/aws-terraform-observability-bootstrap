from opentelemetry import trace

from coffeeshop_barista.models import Order
from coffeeshop_barista.tasks import process_order_task

tracer = trace.get_tracer(__name__)


def process_order_action(order: Order) -> None:
    """Process order action - orchestrates the order processing workflow.

    Args:
        order: The order to process
    """
    with tracer.start_as_current_span("process_order_action") as span:
        span.set_attribute("order.id", order.id)
        span.set_attribute("order.type", order.type)
        span.set_attribute("order.size", order.size)

        process_order_task(order)
