import logging
from typing import TYPE_CHECKING, Any

from opentelemetry import trace
from opentelemetry.propagators.aws.aws_xray_propagator import (
    TRACE_HEADER_KEY,
    AwsXRayPropagator,
)

from coffeeshop_order.config import get_config, get_sqs_client
from coffeeshop_order.models import Order

if TYPE_CHECKING:
    from mypy_boto3_sqs.type_defs import SendMessageResultTypeDef

logger = logging.getLogger(__name__)
tracer = trace.get_tracer(__name__)


def set_aws_trace_header(params: dict[str, Any], **_: Any) -> None:
    """Name the current span in the message's ``AWSTraceHeader``.

    X-Ray links the consumer's trace to whatever this SQS system attribute
    names. Left alone, it names the Lambda function, and the trace map draws
    the link from the function, past the queue. botocore calls this hook after
    the instrumentation has opened the SQS send span, so the header names that
    span and the link starts at the SQS node.
    """
    carrier: dict[str, str] = {}
    AwsXRayPropagator().inject(carrier)
    header = carrier.get(TRACE_HEADER_KEY)
    if header:
        params["MessageSystemAttributes"] = {
            "AWSTraceHeader": {"DataType": "String", "StringValue": header}
        }


def send_order_to_queue(order: Order) -> "SendMessageResultTypeDef":
    client = get_sqs_client()
    client.meta.events.register(
        "before-parameter-build.sqs.SendMessage",
        set_aws_trace_header,
        unique_id="aws-trace-header",
    )

    with tracer.start_as_current_span("send_order_to_queue"):
        response = client.send_message(
            QueueUrl=get_config().order_queue_url,
            MessageBody=order.to_message_body(),
        )

    logger.info(
        "Order sent to queue",
        extra={
            "order_id": order.id,
            "message_id": response["MessageId"],
        },
    )

    return response
