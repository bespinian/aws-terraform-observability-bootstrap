"""Tests for the Lambda handler."""

import json

from coffeeshop_barista.handler import lambda_handler


class MockContext:
    """Mock Lambda context."""

    function_name = "coffeeshop-barista-test"
    memory_limit_in_mb = 512
    invoked_function_arn = (
        "arn:aws:lambda:us-east-1:123456789012:function:coffeeshop-barista-test"
    )
    aws_request_id = "test-request-id"


def test_lambda_handler_success() -> None:
    """Test successful order processing."""
    event = {
        "Records": [
            {
                "messageId": "test-message-1",
                "body": json.dumps(
                    {
                        "id": "test-order-1",
                        "type": "latte",
                        "size": "medium",
                    }
                ),
            }
        ]
    }

    result = lambda_handler(event, MockContext())  # type: ignore

    assert result == {"batchItemFailures": []}


def test_lambda_handler_multiple_messages() -> None:
    """Test processing multiple messages."""
    event = {
        "Records": [
            {
                "messageId": "test-message-1",
                "body": json.dumps(
                    {
                        "id": "test-order-1",
                        "type": "latte",
                        "size": "medium",
                    }
                ),
            },
            {
                "messageId": "test-message-2",
                "body": json.dumps(
                    {
                        "id": "test-order-2",
                        "type": "cappuccino",
                        "size": "large",
                    }
                ),
            },
        ]
    }

    result = lambda_handler(event, MockContext())  # type: ignore

    assert result == {"batchItemFailures": []}


def test_lambda_handler_invalid_message() -> None:
    """Test handling of invalid message."""
    event = {
        "Records": [
            {
                "messageId": "test-message-invalid",
                "body": "invalid json",
            }
        ]
    }

    result = lambda_handler(event, MockContext())  # type: ignore

    assert len(result["batchItemFailures"]) == 1
    assert result["batchItemFailures"][0]["itemIdentifier"] == "test-message-invalid"
