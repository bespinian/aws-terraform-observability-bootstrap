import logging
from typing import TYPE_CHECKING, Any

if TYPE_CHECKING:
    from aws_lambda_typing.context import Context as LambdaContext

from opentelemetry import metrics, trace

from coffeeshop_barista.actions import process_order_action
from coffeeshop_barista.config import get_config
from coffeeshop_barista.models import Order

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
            # One span per message. A batch holds up to 10 messages, each from
            # a different order, so the order ID goes on this span and not on
            # the invocation. X-Ray links this invocation to the traces of the
            # orders in the batch; nothing has to be extracted here.
            with tracer.start_as_current_span(
                "process_message",
                attributes={
                    "message.id": message_id,
                    "messaging.system": "aws_sqs",
                    "messaging.operation": "process",
                    "messaging.destination.name": record.get(
                        "eventSourceARN", ""
                    ).rsplit(":", 1)[-1],
                },
            ) as span:
                # Parsed inside the span, so a message that cannot be read
                # shows up in the trace as a failed span
                order = Order.from_message_body(record["body"])

                span.set_attribute("order.id", order.id)
                # X-Ray indexes only the attributes listed here
                span.set_attribute("aws.xray.annotations", ["order.id"])

                logger.info(
                    f"Processing order {order.id} from message {message_id}",
                    extra={
                        "order_id": order.id,
                        "message_id": message_id,
                    },
                )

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
