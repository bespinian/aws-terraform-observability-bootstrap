import json
from typing import cast

from aws_lambda_typing.context import Context as LambdaContext

from coffeeshop_order.handler import lambda_handler


def main() -> None:
    test_event = {"type": "cappuccino", "size": "large"}

    # Context is not used by handler, so we pass None with type cast
    response = lambda_handler(test_event, cast(LambdaContext, None))

    # Print response
    print(f"\nResponse: {json.dumps(response, indent=2)}")


if __name__ == "__main__":
    main()
