"""The order Lambda names its send span in the message's AWSTraceHeader."""

import os
from collections.abc import Iterator
from typing import cast

import boto3
import pytest
from aws_lambda_typing.context import Context as LambdaContext
from moto import mock_aws
from mypy_boto3_sqs.client import SQSClient
from opentelemetry import trace
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import SimpleSpanProcessor
from opentelemetry.sdk.trace.export.in_memory_span_exporter import (
    InMemorySpanExporter,
)

from coffeeshop_order.handler import lambda_handler

# One provider per test process: the global provider can only be set once.
_exporter = InMemorySpanExporter()
_provider = TracerProvider()
_provider.add_span_processor(SimpleSpanProcessor(_exporter))
trace.set_tracer_provider(_provider)


@pytest.fixture(autouse=True)
def aws_credentials() -> None:
    os.environ["AWS_ACCESS_KEY_ID"] = "testing"
    os.environ["AWS_SECRET_ACCESS_KEY"] = "testing"
    os.environ["AWS_SECURITY_TOKEN"] = "testing"
    os.environ["AWS_SESSION_TOKEN"] = "testing"
    os.environ["AWS_DEFAULT_REGION"] = "us-east-1"


@pytest.fixture
def sqs_queue() -> Iterator[tuple[SQSClient, str]]:
    with mock_aws():
        sqs = boto3.client("sqs")
        queue_url = sqs.create_queue(QueueName="test-queue")["QueueUrl"]
        os.environ["ORDER_QUEUE_URL"] = queue_url
        _exporter.clear()
        yield sqs, queue_url


@mock_aws
def test_message_names_the_send_span_in_aws_trace_header(
    sqs_queue: tuple[SQSClient, str],
) -> None:
    # given
    sqs, queue_url = sqs_queue
    event = {"type": "latte", "size": "medium"}

    # when
    response = lambda_handler(event, cast(LambdaContext, None))

    # then: the send has its own span under the handler's span ...
    assert response["statusCode"] == 200
    spans = {span.name: span for span in _exporter.get_finished_spans()}
    process_order = spans["process_order"]
    send_order = spans["send_order_to_queue"]
    assert send_order.parent is not None
    assert send_order.parent.span_id == process_order.context.span_id

    # ... and the message names it in the X-Ray header. No instrumentation
    # runs in the test, so the innermost span is ours, not the SQS call's.
    messages = sqs.receive_message(
        QueueUrl=queue_url,
        MaxNumberOfMessages=1,
        MessageSystemAttributeNames=["AWSTraceHeader"],
    )
    header = messages["Messages"][0]["Attributes"]["AWSTraceHeader"]
    fields = dict(field.split("=") for field in header.split(";"))

    trace_id = format(send_order.context.trace_id, "032x")
    assert fields["Root"] == f"1-{trace_id[:8]}-{trace_id[8:]}"
    assert fields["Parent"] == format(send_order.context.span_id, "016x")
    assert fields["Sampled"] == "1"
