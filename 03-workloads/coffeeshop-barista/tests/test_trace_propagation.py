"""The barista Lambda continues the trace carried on each SQS record."""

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

PRODUCER_TRACE_ID = "4bf92f3577b34da6a3ce929d0e0e4736"
PRODUCER_SPAN_ID = "00f067aa0ba902b7"


def _record(message_id: str, *, with_context: bool) -> dict[str, Any]:
    record: dict[str, Any] = {
        "messageId": message_id,
        "body": json.dumps({"id": "order-1", "type": "latte", "size": "medium"}),
    }
    if with_context:
        record["messageAttributes"] = {
            "traceparent": {
                "stringValue": f"00-{PRODUCER_TRACE_ID}-{PRODUCER_SPAN_ID}-01",
                "dataType": "String",
            },
            "baggage": {"stringValue": "shop=zurich", "dataType": "String"},
        }
    return record


def _message_span() -> Any:
    spans = [s for s in _exporter.get_finished_spans() if s.name == "process_message"]
    assert len(spans) == 1
    return spans[0]


def test_message_span_continues_producer_trace() -> None:
    _exporter.clear()
    event = {"Records": [_record("m-1", with_context=True)]}

    result = lambda_handler(event, None)  # type: ignore[arg-type]

    assert result == {"batchItemFailures": []}
    span = _message_span()
    assert format(span.context.trace_id, "032x") == PRODUCER_TRACE_ID
    assert span.parent is not None
    assert format(span.parent.span_id, "016x") == PRODUCER_SPAN_ID
    assert span.links == ()  # no invocation span was active in the test


def test_message_span_links_to_invocation_span() -> None:
    _exporter.clear()
    event = {"Records": [_record("m-1", with_context=True)]}
    tracer = trace.get_tracer(__name__)

    with tracer.start_as_current_span("lambda-invocation") as invocation:
        lambda_handler(event, None)  # type: ignore[arg-type]

    span = _message_span()
    assert format(span.context.trace_id, "032x") == PRODUCER_TRACE_ID
    assert [link.context.span_id for link in span.links] == [
        invocation.get_span_context().span_id
    ]


def test_record_without_context_starts_a_new_trace() -> None:
    _exporter.clear()
    event = {"Records": [_record("m-1", with_context=False)]}

    lambda_handler(event, None)  # type: ignore[arg-type]

    span = _message_span()
    assert format(span.context.trace_id, "032x") != PRODUCER_TRACE_ID
    assert span.parent is None
