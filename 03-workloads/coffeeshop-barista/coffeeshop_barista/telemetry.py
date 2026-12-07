from typing import Any

from opentelemetry import propagate, trace
from opentelemetry.context import Context
from opentelemetry.trace import Link


def extract_context(record: dict[str, Any]) -> Context:
    """Rebuild the producer's trace context from an SQS record.

    coffeeshop-order writes the propagator fields (``traceparent``,
    ``baggage``, ``X-Amzn-Trace-Id``) as String message attributes. Lambda
    hands them to us under ``messageAttributes`` with camelCase keys, so we
    flatten them back into the ``{name: value}`` carrier the propagator reads.
    A record without them yields an empty context and the span starts a new
    trace, exactly as before.
    """
    attributes = record.get("messageAttributes") or {}
    carrier = {
        name: attribute["stringValue"]
        for name, attribute in attributes.items()
        if attribute.get("dataType") == "String" and "stringValue" in attribute
    }
    return propagate.extract(carrier)


def invocation_links() -> list[Link]:
    """Link back to the Lambda invocation span, when there is one.

    A message span continues the producer's trace, so the invocation span
    that the ADOT layer opened for this batch is not its parent. The link
    keeps the two traces navigable from either side in X-Ray.
    """
    span_context = trace.get_current_span().get_span_context()
    return [Link(span_context)] if span_context.is_valid else []
