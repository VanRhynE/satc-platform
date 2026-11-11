# SATC Cloud E-Commerce Platform (AWS)

Honours project implementation for the Savanna Artisan Trading Cooperative case (Maodza, 2026).
Multi-tier AWS architecture deployed entirely with CloudFormation, delivered through a
GitHub → CodePipeline → CodeBuild → CodeDeploy pipeline.

## Repository layout

| Path | Purpose |
|---|---|
| `infra/01-network.yaml` | VPC 10.0.0.0/16, 6 subnets in 2 AZs, IGW, NAT, route tables, gateway endpoints, NACLs, security groups, VPC Flow Logs |
| `infra/02-security.yaml` | KMS key, IAM roles (EC2Role, LambdaRole, RDSRole), MFA-enforced admin group, CloudTrail, AWS Config rules, WAF |
| `infra/03-data.yaml` | RDS PostgreSQL Multi-AZ + read replica, DynamoDB tables, S3 media bucket |
| `infra/04-cache.yaml` | ElastiCache for Redis (TLS + KMS) |
| `infra/05-app.yaml` | Launch template, ALB, Auto Scaling, staging instance, CloudFront, Cognito, API Gateway, Lambda, SQS + DLQ |
| `infra/06-monitoring.yaml` | SNS, CloudWatch alarms, dashboard, Logs Insights queries, X-Ray group |
| `infra/07-cicd.yaml` | CodeConnections, CodeBuild, CodeDeploy (staging + production), CodePipeline |
| `app/` | Node.js storefront API (Express) running on EC2 |
| `lambda/` | Python order API + fulfilment worker (embedded inline in `05-app.yaml`) |
| `frontend/` | Progressive web app served from S3 via CloudFront |
| `appspec.yml`, `scripts/` | CodeDeploy lifecycle hooks (stop, install, start, validate) |
| `buildspec.yml` | CodeBuild: ESLint, npm audit, unit tests (JUnit report), packaging |
| `tests/jmeter/` | JMeter plan: 100 concurrent users |
| `tools/` | CloudShell scripts: deploy, seed, functional/security tests, teardown |

## Deploy (AWS CloudShell, eu-north-1 Stockholm)

```bash
unzip satc-platform.zip && cd satc-platform
./tools/deploy.sh all        # network, security, data, cache, app, monitoring (~45 min)
./tools/post-deploy.sh       # seed data, upload site, create test user
./tools/functional-tests.sh
./tools/security-tests.sh
./tools/deploy.sh cicd       # then activate the GitHub connection in the console
./tools/teardown.sh          # delete everything when finished
```

Stack deletion order is the reverse of creation (the teardown script handles this).
