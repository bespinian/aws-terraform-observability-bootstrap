"""Tests for order service handler."""

import json
import os
from collections.abc import Iterator
from typing import cast

import boto3
import pytest
from aws_lambda_typing.context import Context as LambdaContext
from moto import mock_aws
from mypy_boto3_sqs.client import SQSClient

from coffeeshop_order.handler import lambda_handler


@pytest.fixture(autouse=True)
def aws_credentials() -> None:
    """Mock AWS credentials for moto."""
    os.environ["AWS_ACCESS_KEY_ID"] = "testing"
    os.environ["AWS_SECRET_ACCESS_KEY"] = "testing"
    os.environ["AWS_SECURITY_TOKEN"] = "testing"
    os.environ["AWS_SESSION_TOKEN"] = "testing"
    os.environ["AWS_DEFAULT_REGION"] = "us-east-1"


@pytest.fixture
def sqs_queue() -> Iterator[tuple[SQSClient, str]]:
    with mock_aws():
        sqs = boto3.client("sqs")
        queue = sqs.create_queue(QueueName="test-queue")
        queue_url = queue["QueueUrl"]
        os.environ["ORDER_QUEUE_URL"] = queue_url
        yield sqs, queue_url


@mock_aws
def test_lambda_handler_success(sqs_queue: tuple[SQSClient, str]) -> None:
    # given
    sqs, queue_url = sqs_queue
    event = {"type": "latte", "size": "medium"}

    # when
    response = lambda_handler(event, cast(LambdaContext, None))

    # then
    assert response["statusCode"] == 200
    body = json.loads(response["body"])
    assert body["message"] == "Order created successfully"

    messages = sqs.receive_message(QueueUrl=queue_url, MaxNumberOfMessages=1)
    assert "Messages" in messages
    assert len(messages["Messages"]) == 1

    message_body = json.loads(messages["Messages"][0]["Body"])
    assert message_body["type"] == "latte"
    assert message_body["size"] == "medium"
    assert message_body["id"] == body["order_id"]
    assert "created_at" in message_body


@mock_aws
def test_lambda_handler_invalid_input(sqs_queue: tuple[SQSClient, str]) -> None:
    # given
    sqs, queue_url = sqs_queue
    event = {"invalid": "data"}

    # when
    response = lambda_handler(event, cast(LambdaContext, None))

    assert response["statusCode"] == 500
    body = json.loads(response["body"])
    assert "error" in body

    # Verify no message was sent to queue
    messages = sqs.receive_message(QueueUrl=queue_url, MaxNumberOfMessages=1)
    assert "Messages" not in messages  # Queue should be empty
