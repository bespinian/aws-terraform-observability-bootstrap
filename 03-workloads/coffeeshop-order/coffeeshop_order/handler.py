import json
import logging
from typing import TYPE_CHECKING, Any

if TYPE_CHECKING:
    from aws_lambda_typing.context import Context as LambdaContext

from opentelemetry import metrics, trace

from coffeeshop_order.actions.process_order_action import process_order
from coffeeshop_order.config import get_config
from coffeeshop_order.models.OrderInput import OrderInput

logger = logging.getLogger(__name__)
tracer = trace.get_tracer(__name__)
meter = metrics.get_meter(__name__)

orders_created_counter = meter.create_counter(
    name="orders.created",
    description="Number of orders created",
    unit="1",
)

orders_error_counter = meter.create_counter(
    name="orders.error",
    description="Number of orders that encountered errors",
    unit="1",
)


def lambda_handler(event: dict[str, str], _context: "LambdaContext") -> dict[str, Any]:
    """Lambda handler for processing order requests.

    Expected event format:
        {
            "type": "latte",
            "size": "medium"
        }

    Args:
        event: Lambda event
        _context: Lambda context

    Returns:
        Response with statusCode, headers, and JSON body
    """
    try:
        order_input = OrderInput(**event)

        with tracer.start_as_current_span("process_order") as span:
            order = process_order(order_input)

            # Add trace attributes
            span.set_attribute("order.id", order.id)
            span.set_attribute("order.type", order.type)
            span.set_attribute("order.size", order.size)
            # X-Ray indexes only the attributes listed here, which makes the
            # order ID a filter on the Traces page: annotation[order.id] = "..."
            span.set_attribute("aws.xray.annotations", ["order.id"])

        orders_created_counter.add(
            1,
            attributes={
                "service": get_config().service_name,
                "order.type": order.type,
                "order.size": order.size,
            },
        )

        return {
            "statusCode": 200,
            "headers": {"Content-Type": "application/json"},
            "body": json.dumps(
                {
                    "message": "Order created successfully",
                    "order_id": order.id,
                }
            ),
        }

    except Exception as _e:
        logger.exception("Failed to process order")
        orders_error_counter.add(1, attributes={"service": get_config().service_name})

        return {
            "statusCode": 500,
            "headers": {"Content-Type": "application/json"},
            "body": json.dumps({"error": "Internal server error"}),
        }
