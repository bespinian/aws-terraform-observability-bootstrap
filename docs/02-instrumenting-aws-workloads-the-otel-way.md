# Instrumenting AWS Workloads the OTel Way

> **Part 2 of the [series](../README.md#blog-post-series).**
> Previous: [No Account Left Behind](01-no-account-left-behind.md).
> Matches the tag `v2.0-otel`.

[Part 1](01-no-account-left-behind.md) linked every workload account to a central Observability account.
Here we instrument the Coffee Shop with OpenTelemetry and follow one order from the `order` service, across an SQS queue and an account boundary, into the `barista` service.

## Challenge

- **No traces:** each Lambda logs its own run; nothing ties two invocations to the same order.
- **No business metrics:** CloudWatch reports invocations and errors, not orders created or failed.
- **Context stops at the queue:** producer and consumer never call each other, so a trace started in `order` ends there.

## Solution

The AWS Distro for OpenTelemetry (ADOT) Lambda layer:

- Auto-instruments the function and runs an OpenTelemetry Collector next to it.
- Exports traces to X-Ray and metrics to CloudWatch.
- Leaves application code vendor-neutral: it imports only the OpenTelemetry API.

The OAM link from Part 1 shows all of it in the Observability account. `02-observability` is unchanged.

```
 coffeeshop-order account                      coffeeshop-barista account
┌──────────────────────────────────┐          ┌──────────────────────────────┐
│ order Lambda ──► SQS orders queue ├─────────►│ barista Lambda               │
│  + ADOT layer    (trace context   │          │  + ADOT layer                │
│                   in attributes)  │          │                              │
└───────────────┬──────────────────┘          └──────────────┬───────────────┘
                │ traces, metrics, logs                       │
                └──────────────► OAM link ◄───────────────────┘
                                    │
                         observability account
```

## What Changed Since Part 1

Two Python services replace the placeholder Lambda:

- `coffeeshop-order` creates an order and sends it to an SQS queue it owns.
- `coffeeshop-barista` is triggered by that queue and processes the order.

```
03-workloads/
├── coffeeshop-order/
│   ├── coffeeshop_order/              # Lambda source
│   │   ├── adot/collector-config.yaml # Collector pipelines
│   │   ├── handler.py                 # spans + metrics
│   │   └── tasks/send_order_to_queue_task.py  # injects trace context
│   ├── terraform/                     # shared module: Lambda, SQS queue, DLQ
│   │   ├── dev/                       # root module for the dev account
│   │   └── staging/                   # root module for the staging account
│   ├── tests/
│   ├── build-uv-locked.sh             # builds lambda-deployment.zip
│   └── Justfile
└── coffeeshop-barista/
    ├── coffeeshop_barista/
    │   ├── adot/collector-config.yaml
    │   ├── handler.py                 # one span per SQS message
    │   └── telemetry.py               # extracts trace context
    ├── terraform/
    │   ├── dev/
    │   └── staging/
    ├── tests/
    ├── build-uv-locked.sh
    └── Justfile
```

## The ADOT Lambda Layer

```hcl
locals {
  # ADOT Lambda layer for OpenTelemetry (Python, x86_64)
  adot_layer_arn = "arn:aws:lambda:${data.aws_region.current.region}:901920570463:layer:aws-otel-python-amd64-ver-1-29-0:1"
}

module "lambda" {
  # ...
  layers = [local.adot_layer_arn]

  environment_variables = {
    # ADOT configuration
    OPENTELEMETRY_COLLECTOR_CONFIG_FILE = "/var/task/coffeeshop_order/adot/collector-config.yaml"
    AWS_LAMBDA_EXEC_WRAPPER             = "/opt/otel-instrument"

    # OTEL configuration
    OTEL_RESOURCE_ATTRIBUTES    = "aws.log.group.names=/aws/lambda/${local.function_name}"
    OTEL_PYTHON_LOG_CORRELATION = true
    OTEL_PROPAGATORS            = "tracecontext,baggage,xray"
  }
}
```

| Variable                              | Effect                                                                    |
|---------------------------------------|---------------------------------------------------------------------------|
| `AWS_LAMBDA_EXEC_WRAPPER`             | Starts the function through the layer's wrapper: SDK + auto-instrumentation |
| `OPENTELEMETRY_COLLECTOR_CONFIG_FILE` | Collector config, shipped inside the deployment package                   |
| `OTEL_RESOURCE_ATTRIBUTES`            | Attaches the function's log group to every span, linking traces to logs   |
| `OTEL_PYTHON_LOG_CORRELATION`         | Adds trace and span ID to every log record                                |
| `OTEL_PROPAGATORS`                    | Context formats to write and read: W3C `traceparent`, W3C `baggage`, X-Ray header |

The function's role must be able to deliver what the Collector exports:

```hcl
policy_statements = {
  xray = {
    effect    = "Allow"
    actions   = ["xray:PutTraceSegments", "xray:PutTelemetryRecords"]
    resources = ["*"]
  }
  cloudwatch_logs = {
    effect    = "Allow"
    actions   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["*"]
  }
  cloudwatch_metrics = {
    effect    = "Allow"
    actions   = ["cloudwatch:PutMetricData"]
    resources = ["*"]
  }
}
```

`cloudwatch_logs` is required because metrics leave the Collector as log events in their own log group, outside the `/aws/lambda/*` group the Lambda module already covers.

## The Collector Pipeline

```yaml
receivers:
  otlp:
    protocols:
      grpc:
        endpoint: "localhost:4317"
      http:
        endpoint: "localhost:4318"

exporters:
  awsxray:
    indexed_attributes:
      - order.id
      - order.type
      - order.size
  awsemf:
    retain_initial_value_of_delta_metric: true

service:
  pipelines:
    traces:
      receivers: [otlp]
      exporters: [awsxray]
    metrics:
      receivers: [otlp]
      exporters: [awsemf]
```

- `awsxray`: spans to X-Ray. `indexed_attributes` become searchable X-Ray annotations. The barista config also indexes `message.id`.
- `awsemf`: metrics as CloudWatch Embedded Metric Format log events, which CloudWatch turns into metrics.
- `retain_initial_value_of_delta_metric`: keeps a counter's first data point. Without it, a function handling one order per cold start reports nothing.

## Custom Spans and Metrics

Auto-instrumentation covers the invocation and AWS SDK calls. Business spans and counters are added by hand:

```python
from opentelemetry import metrics, trace

tracer = trace.get_tracer(__name__)
meter = metrics.get_meter(__name__)

orders_created_counter = meter.create_counter(
    name="orders.created",
    description="Number of orders created",
    unit="1",
)


def lambda_handler(event, _context):
    order_input = OrderInput(**event)

    with tracer.start_as_current_span("process_order") as span:
        order = process_order(order_input)

        span.set_attribute("order.id", order.id)
        span.set_attribute("order.type", order.type)
        span.set_attribute("order.size", order.size)

    orders_created_counter.add(
        1,
        attributes={
            "service": get_config().service_name,
            "order.type": order.type,
            "order.size": order.size,
        },
    )
```

| Service   | Metric             | Counts                               |
|-----------|--------------------|--------------------------------------|
| `order`   | `orders.created`   | Orders created and sent to the queue |
| `order`   | `orders.error`     | Requests that failed                 |
| `barista` | `orders.processed` | Orders processed                     |
| `barista` | `orders.failed`    | Messages that failed and are retried |

## Carrying the Trace Across SQS

Producer and consumer share only a message, so the trace context travels on it.

### Producer: inject

`coffeeshop-order` serialises the current context into SQS message attributes:

```python
from opentelemetry import propagate


def trace_context_message_attributes():
    carrier = {}
    propagate.inject(carrier)
    return {
        key: {"DataType": "String", "StringValue": value}
        for key, value in carrier.items()
    }


def send_order_to_queue(order):
    return get_sqs_client().send_message(
        QueueUrl=get_config().order_queue_url,
        MessageBody=order.to_message_body(),
        MessageAttributes=trace_context_message_attributes(),
    )
```

With `OTEL_PROPAGATORS = "tracecontext,baggage,xray"`, a message carries up to three attributes: `traceparent`, `baggage`, `X-Amzn-Trace-Id`.

### Consumer: extract

Lambda delivers the attributes under `messageAttributes` with camelCase keys. `telemetry.py` flattens them back into a carrier:

```python
def extract_context(record):
    attributes = record.get("messageAttributes") or {}
    carrier = {
        name: attribute["stringValue"]
        for name, attribute in attributes.items()
        if attribute.get("dataType") == "String" and "stringValue" in attribute
    }
    return propagate.extract(carrier)
```

The handler starts one span per message, parented on the extracted context:

```python
with tracer.start_as_current_span(
    "process_message",
    context=extract_context(record),
    links=invocation_links(),
) as span:
    span.set_attribute("message.id", message_id)
    span.set_attribute("order.id", order.id)

    process_order_action(order)
```

- **One span per message:** a batch holds up to 10 messages, each possibly from a different trace. One invocation span cannot have ten parents.
- **Link to the invocation:** the message span continues the producer's trace, so the ADOT invocation span is not its parent. `invocation_links()` adds a span link, keeping both traces reachable from each other.
- **No attributes:** the context is empty and the span starts a new trace.

## Deploying

Requires Part 1 (`01-org-bootstrap`, `02-observability`), [uv](https://docs.astral.sh/uv/), [just](https://just.systems/), `zip`, `jq`.

### Run the Tests

No AWS access needed. The order tests assert the message carries the handler's trace ID; the barista tests assert the message span continues it.

```bash
cd 03-workloads/coffeeshop-order
just install
just test

cd ../coffeeshop-barista
just install
just test
```

### Deploy coffeeshop-order-dev

> Use coffeeshop-order-dev administrator account credentials

```bash
cd 03-workloads/coffeeshop-order

# Build lambda-deployment.zip with Lambda-compatible wheels
bash build-uv-locked.sh

cd terraform/dev
terraform init
terraform plan -var barista_account_id=<barista_dev_account_id>
terraform apply -var barista_account_id=<barista_dev_account_id>
```

`barista_account_id` goes into the queue's resource policy: the barista consumes the queue from another account, which SQS only permits when the queue allows that account.

```hcl
data "aws_iam_policy_document" "orders_consumers" {
  statement {
    sid       = "AllowCrossAccountConsume"
    effect    = "Allow"
    actions   = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:GetQueueAttributes"]
    resources = [aws_sqs_queue.orders.arn]

    principals {
      type        = "AWS"
      identifiers = [for id in var.consumer_account_ids : "arn:aws:iam::${id}:root"]
    }
  }
}
```

The policy names the account, not the barista role: the role does not exist yet when the order service deploys. The role's own IAM policy still decides which role may read.

The barista needs the queue outputs:

```bash
terraform output orders_queue_url
terraform output orders_queue_arn
```

### Deploy coffeeshop-barista-dev

> Use coffeeshop-barista-dev administrator account credentials

```bash
cd 03-workloads/coffeeshop-barista
bash build-uv-locked.sh

cd terraform/dev
terraform init
terraform apply \
    -var orders_queue_url=<orders_queue_url> \
    -var orders_queue_arn=<orders_queue_arn>
```

### Migrate Terraform state to S3

See [Terraform: chicken/egg problem](01-no-account-left-behind.md#terraform-chickenegg-problem).
The backend block is in each service's `terraform/dev/main.tf`.

### Staging

Repeat both deployments from `terraform/staging` with the staging account credentials.

## Verifying

### Place an order

> Use coffeeshop-order-dev administrator account credentials

```bash
aws lambda invoke \
    --function-name coffeeshop-order-dev \
    --payload '{"type": "latte", "size": "medium"}' \
    --cli-binary-format raw-in-base64-out \
    /dev/stdout
```

Or `just invoke-lambda dev` from `03-workloads/coffeeshop-order`. The response contains the `order_id`.

### Follow it in the Observability account

> Use observability administrator account credentials

- **Trace map:** `coffeeshop-order-dev` and `coffeeshop-barista-dev` appear connected across accounts.
- **One order:** search traces by the annotation, named `order_id` or `order.id` depending on the Collector version:
    ```
    annotation.order_id = "<order_id>"
    ```
  The trace shows `process_order` in the order service, then `process_message` → `process_order_action` in the barista service.
- **Logs:** records of both functions carry the trace ID, so the trace view lists the matching lines.
- **Metrics:** `orders.created` and `orders.processed`, with `order.type` and `order.size` as dimensions.

## Cleanup

Destroy the barista before the order service: its trigger depends on the order queue.

- Delete coffeeshop-barista-dev Resources:
    > Use coffeeshop-barista-dev administrator account credentials
    ```bash
    cd 03-workloads/coffeeshop-barista/terraform/dev

    # migrate terraform state to local
    rm backend_override.tf
    terraform init -migrate-state

    # run
    terraform destroy
    ```
- Repeat for
  - `03-workloads/coffeeshop-barista/terraform/staging/`
  - `03-workloads/coffeeshop-order/terraform/dev/`
  - `03-workloads/coffeeshop-order/terraform/staging/`
- Delete the Observability resources and the Organization: [Part 1: Cleanup](01-no-account-left-behind.md#cleanup).

## Key Takeaways

- **ADOT layer**: tracing and metrics from a layer ARN and two environment variables
- **Vendor-neutral code**: the application imports the OpenTelemetry API; the Collector decides where data goes
- **Queues drop trace context**: inject on send, extract on receive
- **One span per message**, linked to the invocation, keeps batches readable
- **The OAM link from Part 1** carries the new traces and metrics unchanged
