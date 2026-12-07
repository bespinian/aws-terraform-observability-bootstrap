"""Local handler for testing barista service without Lambda."""

import json


def main() -> None:
    """Run the handler locally with a sample SQS event."""
    from coffeeshop_barista.handler import lambda_handler

    # Sample SQS event with an order
    event = {
        "Records": [
            {
                "messageId": "test-message-123",
                "body": json.dumps(
                    {
                        "id": "order-local-001",
                        "type": "cappuccino",
                        "size": "large",
                    }
                ),
                "attributes": {},
                "messageAttributes": {},
                "md5OfBody": "",
                "eventSource": "aws:sqs",
                "eventSourceARN": "arn:aws:sqs:us-east-1:123456789012:test-queue",
                "awsRegion": "us-east-1",
            }
        ]
    }

    # Mock Lambda context
    class MockContext:
        function_name = "coffeeshop-barista-local"
        memory_limit_in_mb = 512
        invoked_function_arn = (
            "arn:aws:lambda:us-east-1:123456789012:function:coffeeshop-barista-local"
        )
        aws_request_id = "local-request-id"

    result = lambda_handler(event, MockContext())  # type: ignore
    print("\nResult:")
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
