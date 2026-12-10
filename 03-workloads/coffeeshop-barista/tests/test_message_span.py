"""The barista Lambda records one span per SQS message."""

import json
from typing import Any

from opentelemetry import trace
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import SimpleSpanProcessor
from opentelemetry.sdk.trace.export.in_memory_span_exporter import (
    InMemorySpanExporter,
)

from coffeeshop_barista.handler import lambda_handler

# One provider per test process: the global provider can only be set once.
_exporter = InMemorySpanExporter()
_provider = TracerProvider()
_provider.add_span_processor(SimpleSpanProcessor(_exporter))
trace.set_tracer_provider(_provider)


def _record(message_id: str, order_id: str) -> dict[str, Any]:
    return {
        "messageId": message_id,
        "eventSourceARN": "arn:aws:sqs:us-east-1:123456789012:orders",
        "body": json.dumps({"id": order_id, "type": "latte", "size": "medium"}),
    }


def test_each_message_gets_a_span_inside_the_invocation() -> None:
    _exporter.clear()
    event = {"Records": [_record("m-1", "order-1"), _record("m-2", "order-2")]}
    tracer = trace.get_tracer(__name__)

    with tracer.start_as_current_span("lambda-invocation") as invocation:
        result = lambda_handler(event, None)  # type: ignore[arg-type]

    assert result == {"batchItemFailures": []}
    spans = [s for s in _exporter.get_finished_spans() if s.name == "process_message"]
    assert len(spans) == 2
    for span, order_id in zip(spans, ["order-1", "order-2"], strict=True):
        assert span.attributes is not None
        assert span.attributes["order.id"] == order_id
        assert span.parent is not None
        assert span.parent.span_id == invocation.get_span_context().span_id
        assert span.attributes["messaging.destination.name"] == "orders"


def test_order_id_is_listed_as_an_xray_annotation() -> None:
    _exporter.clear()

    lambda_handler({"Records": [_record("m-1", "order-1")]}, None)  # type: ignore[arg-type]

    (span,) = [s for s in _exporter.get_finished_spans() if s.name == "process_message"]
    assert span.attributes is not None
    assert span.attributes["aws.xray.annotations"] == ("order.id",)


def test_unreadable_message_is_reported_and_leaves_a_failed_span() -> None:
    _exporter.clear()
    bad = {"messageId": "m-bad", "body": "not json"}
    event = {"Records": [bad, _record("m-2", "order-2")]}

    result = lambda_handler(event, None)  # type: ignore[arg-type]

    assert result == {"batchItemFailures": [{"itemIdentifier": "m-bad"}]}
    failed, ok = [
        s for s in _exporter.get_finished_spans() if s.name == "process_message"
    ]
    assert failed.attributes is not None
    assert failed.attributes["message.id"] == "m-bad"
    assert not failed.status.is_ok
    assert ok.status.is_ok or ok.status.status_code.name == "UNSET"
