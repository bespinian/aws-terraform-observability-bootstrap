# AWS Observability with Terraform

Centralized logs, metrics, and traces for a multi-account AWS Organization.

The example is a "Coffee Shop": two microservices (`order`, `barista`), one AWS account each, reporting into a dedicated Observability account.

![central-monitoring](docs/01-images/central-monitoring.png)

## Blog Post Series

Each post builds on the previous one and has its own guide and Git tag.

| # | Guide                                                                                           | Blog Post                                                            | Tag                   | Description                                       |
|---|-------------------------------------------------------------------------------------------------|----------------------------------------------------------------------|-----------------------|---------------------------------------------------|
| 1 | [No Account Left Behind](docs/01-no-account-left-behind.md)                                     | [bespinian.io](https://bespinian.io/en/blog/no-account-left-behind/) | `v1.0-oam-foundation` | Cross-account observability with CloudWatch OAM   |
| 2 | [Instrumenting AWS Workloads the OTel Way](docs/02-instrumenting-aws-workloads-the-otel-way.md) | coming soon                                                          | `v2.0-otel`           | OpenTelemetry traces, metrics and logs across SQS |
| 3 | Hybrid Cloud Observability: On-Prem Meets AWS                                                   | coming soon                                                          | `v3.0-hybrid`         | On-premises to AWS monitoring                     |

A tag is the repository as its post describes it. `main` holds the latest part.

```bash
git clone https://github.com/bespinian/aws-terraform-observability-bootstrap.git
cd aws-terraform-observability-bootstrap
git checkout v2.0-otel  # or the tag for your blog post
```

## Repository Layout

Apply in order, each with a different account's credentials.

| Directory          | Contents                                                         | Credentials           | Part |
|--------------------|------------------------------------------------------------------|-----------------------|------|
| `01-org-bootstrap` | OUs, accounts, delegated administration, SCPs                    | management account    | 1    |
| `02-observability` | OAM sink, StackSet linking every workload account                | observability account | 1    |
|                    | Transaction Search, Application Signals sharing                  |                       | 2    |
| `03-workloads`     | `coffeeshop-order` (Lambda + SQS), `coffeeshop-barista` (Lambda) | each workload account | 2    |
| `docs`             | One guide per blog post, images                                  |                       |      |

Part 1 deploys a placeholder function to the workload accounts; it exists only in the `v1.0-oam-foundation` tag.

Each service in `03-workloads` holds its Python package, tests, a `terraform` folder with `dev` and `staging` roots, and a `Justfile`. Run `just` to list the recipes.

## Where to Start

- New: [Part 1](docs/01-no-account-left-behind.md) creates the Organization and the cross-account link every later part relies on.
- Organization and OAM link in place: [Part 2](docs/02-instrumenting-aws-workloads-the-otel-way.md).
- Teardown: [Cleanup](docs/02-instrumenting-aws-workloads-the-otel-way.md#cleanup).
