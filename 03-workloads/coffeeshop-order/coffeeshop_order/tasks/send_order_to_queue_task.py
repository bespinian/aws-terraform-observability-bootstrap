import logging
from typing import TYPE_CHECKING, Any

from opentelemetry import propagate

from coffeeshop_order.config import get_config, get_sqs_client
from coffeeshop_order.models import Order

if TYPE_CHECKING:
    from mypy_boto3_sqs.type_defs import (
        MessageAttributeValueTypeDef,
        SendMessageResultTypeDef,
    )

logger = logging.getLogger(__name__)


def trace_context_message_attributes() -> dict[str, "MessageAttributeValueTypeDef"]:
    """Serialise the current trace context into SQS message attributes.

    The botocore instrumentation adds the X-Ray header to the HTTPS call to
    SQS, but SQS does not copy that header onto the message it stores, so the
    consumer would start a new trace. We carry the context ourselves, the same
    way the instrumentation does for SNS: one String message attribute per
    propagator field (``traceparent``, ``baggage``, ``X-Amzn-Trace-Id``).
    """
    carrier: dict[str, Any] = {}
    propagate.inject(carrier)
    return {
        key: {"DataType": "String", "StringValue": value}
        for key, value in carrier.items()
    }


def send_order_to_queue(order: Order) -> "SendMessageResultTypeDef":
    message_attributes = trace_context_message_attributes()

    response = get_sqs_client().send_message(
        QueueUrl=get_config().order_queue_url,
        MessageBody=order.to_message_body(),
        MessageAttributes=message_attributes,
    )

    logger.info(
        "Order sent to queue",
        extra={
            "order_id": order.id,
            "message_id": response["MessageId"],
            "trace_attributes": sorted(message_attributes),
        },
    )

    return response
