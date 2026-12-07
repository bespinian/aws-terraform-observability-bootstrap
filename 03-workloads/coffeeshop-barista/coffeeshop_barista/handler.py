import logging
from typing import TYPE_CHECKING, Any

if TYPE_CHECKING:
    from aws_lambda_typing.context import Context as LambdaContext

from opentelemetry import metrics, trace

from coffeeshop_barista.actions import process_order_action
from coffeeshop_barista.config import get_config
from coffeeshop_barista.models import Order
from coffeeshop_barista.telemetry import extract_context, invocation_links

logger = logging.getLogger(__name__)
tracer = trace.get_tracer(__name__)
meter = metrics.get_meter(__name__)

orders_processed_counter = meter.create_counter(
    name="orders.processed",
    description="Number of orders processed by barista",
    unit="1",
)

orders_failed_counter = meter.create_counter(
    name="orders.failed",
    description="Number of orders that failed processing",
    unit="1",
)


def lambda_handler(event: dict[str, Any], _context: "LambdaContext") -> dict[str, Any]:
    """Lambda handler for processing SQS messages with orders.

    Expected SQS event format:
        {
            "Records": [
                {
                    "body": '{"id": "...", "type": "latte", "size": "medium"}',
                    "messageId": "...",
                    ...
                }
            ]
        }

    Args:
        event: SQS event with Records
        _context: Lambda context

    Returns:
        Response with batch item failures (if any)
    """
    batch_item_failures = []

    for record in event.get("Records", []):
        message_id = record["messageId"]

        try:
            # Parse order from message body
            message_body = record["body"]
            order = Order.from_message_body(message_body)

            logger.info(
                f"Processing order {order.id} from message {message_id}",
                extra={
                    "order_id": order.id,
                    "message_id": message_id,
                },
            )

            # Continue the trace that coffeeshop-order started: the record
            # carries its context as message attributes, so this span is a
            # child of the producer's span rather than a new root.
            with tracer.start_as_current_span(
                "process_message",
                context=extract_context(record),
                links=invocation_links(),
            ) as span:
                span.set_attribute("message.id", message_id)
                span.set_attribute("order.id", order.id)

                process_order_action(order)

            # Increment success counter
            orders_processed_counter.add(
                1,
                attributes={
                    "service": get_config().service_name,
                    "order.type": order.type,
                    "order.size": order.size,
                },
            )

            logger.info(
                f"Successfully processed order {order.id}",
                extra={
                    "order_id": order.id,
                    "message_id": message_id,
                    "status": "success",
                },
            )

        except Exception as e:
            logger.exception(
                f"Failed to process message {message_id}: {e}",
                extra={
                    "message_id": message_id,
                    "error": str(e),
                },
            )

            # Increment failure counter
            orders_failed_counter.add(
                1,
                attributes={"service": get_config().service_name},
            )

            # Add to batch item failures for retry
            batch_item_failures.append({"itemIdentifier": message_id})

    return {"batchItemFailures": batch_item_failures}
