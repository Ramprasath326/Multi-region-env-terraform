# Multi-region-env-terraform

A multi-environment (dev, stage, prod), multi-region (Ohio and Oregon) AWS platform for containerised applications, written in Terraform and delivered with GitHub Actions. Every change goes through a pull request, every deploy is a pipeline run, and no AWS keys are stored anywhere.

**Status:** a practice platform that has run end to end in both regions. The expensive parts (NAT gateways, load balancers, services) are switched off between test windows. The free base (networks, registries, state, roles) stays in place.

## What it demonstrates

- Remote Terraform state with locking, one state file per environment and region
- Reusable modules for the network, container registry, load balancer and ECS Fargate service
- A pull-request pipeline: static checks, read-only plans posted on the PR, one required gate
- An apply pipeline that promotes each merge from dev to stage to prod, with a human approval before prod
- Short-lived AWS credentials through GitHub OIDC, with trust pinned to immutable repository IDs
- An image pipeline: build once, immutable git-SHA tags, replication to the second region
- Cost controls: per-environment switches and teardown through pull requests
- A runbook that rebuilt the whole environment in a new AWS account

## Architecture

### Delivery flow

```mermaid
flowchart LR
  dev["Developer"] -->|"feature branch + pull request"| pr["terraform-pr"]
  pr --> detect["detect changed environments"]
  pr --> static["fmt, tflint, Checkov"]
  detect --> plan["plan with read-only OIDC role"]
  plan --> gate{"gate: required check"}
  static --> gate
  gate -->|"review + squash merge"| main["main branch"]
  main --> d["apply dev"]
  d --> s["apply stage"]
  s --> p["apply prod Ohio<br/>reviewer approval"]
  p --> o["apply prod Oregon<br/>reviewer approval"]
```

### One region at runtime

```mermaid
flowchart TB
  user["Internet users"] --> alb["Application Load Balancer<br/>public subnets, 2 to 3 AZs"]
  alb --> task["ECS Fargate tasks<br/>private subnets"]
  task --> nat["NAT gateway<br/>none, single or one per AZ"]
  nat --> svc["ECR, Secrets Manager, CloudWatch Logs"]
  task -.-> s3["S3 gateway endpoint"]
```

### Application images

```mermaid
flowchart LR
  app["change under app/ on main"] --> build["build-push<br/>tag = git SHA"]
  build --> ecr1["ECR us-east-2<br/>dev-app, stage-app, prod-app"]
  ecr1 -->|"replication, prod- prefix"| ecr2["ECR us-west-2<br/>prod-app"]
```

## Repository layout

```
bootstrap/            state bucket, OIDC provider and IAM roles (applied once, by hand)
modules/              vpc, ecr, alb, ecs-service
envs/
  dev/us-east-2/
  stage/us-east-2/
  prod/us-east-2/
  prod/us-west-2/
app/                  sample application image (a page that shows the git SHA)
scripts/              evidence capture script
docs/                 decisions.md, runbook-new-account.md, evidence/
.github/workflows/    terraform-pr, terraform-apply, terraform-apply-env, build-push
```

## Environments

| Environment | Region | CIDR | AZs | Modules | Notes |
| --- | --- | --- | --- | --- | --- |
| dev | us-east-2 | 10.10.0.0/16 | 3 | local path, always latest | applies automatically |
| stage | us-east-2 | 10.20.0.0/16 | 2 | git tag v1.0.0 | applies after dev |
| prod | us-east-2 | 10.30.0.0/16 | 3 | git tag v1.0.0 | reviewer approval |
| prod | us-west-2 | 10.31.0.0/16 | 3 | git tag v1.0.0 | reviewer approval, images replicated from Ohio |

Dev floats on the latest modules, while stage and prod move only when the tag is raised on purpose.

## How a change reaches AWS

1. Branch from `main` and open a pull request.
2. `terraform-pr` detects the changed environments (a module or workflow change selects all of them), runs `terraform fmt`, tflint and Checkov (report only), and posts a read-only plan on the pull request with the account ID redacted.
3. The required `gate` check must pass. Merge with squash.
4. `terraform-apply` runs on `main`. For each environment in order (dev, stage, prod, prod-oregon) it plans and applies the saved plan only if there are changes. The prod jobs wait for a reviewer. Applies queue per environment and are never cancelled.
5. A change under `app/` builds one image and pushes it to every environment's repository, tagged with the git SHA. Deploying it is a pull request that sets `image_tag` in the environment's tfvars.

## Security model

| Role | Who can assume it | What it can do |
| --- | --- | --- |
| `gha-tf-plan` | pull-request runs only | read-only, plus writes to the state lock file |
| `gha-tf-apply-<env>` | jobs in the GitHub Environment of that name, on `main` | AdministratorAccess (a documented practice shortcut, see decision 006) |
| `gha-ecr-push` | workflows on `main` | push images to the dev, stage and prod repositories |

- No stored credentials: GitHub OIDC gives short-lived tokens, and trust policies pin the numeric owner and repository IDs, which cannot be reused after a rename or delete.
- The provider refuses to run against any AWS account other than the allowed one.
- Secrets live in AWS Secrets Manager. Terraform manages the container only, because the read-only plan role must never read secret values. The value is set per region, and the ECS execution role can read that one ARN.
- A branch ruleset requires a pull request and the gate check, and blocks force pushes and deletion on `main`. Pre-commit runs `terraform fmt`, tflint and gitleaks, and workflow actions are pinned to commit SHAs.

## Cost controls

Each environment's tfvars holds the switches for everything that bills by the hour:

```
nat_mode       = "none"   # none, single or per_az
enable_alb     = false
enable_service = false
```

A test window is a pull request that turns them on, and the teardown is another pull request that turns them off. After a teardown, check that nothing is left:

```
aws ec2 describe-nat-gateways --region us-east-2 --filter Name=state,Values=available --query 'NatGateways[].NatGatewayId'
aws elbv2 describe-load-balancers --region us-east-2 --query 'LoadBalancers[].LoadBalancerName'
aws ecs list-clusters --region us-east-2
```

Repeat with `--region us-west-2` for Oregon. All three lists should be empty.

## Incidents and what they taught

| What happened | Cause | Outcome |
| --- | --- | --- |
| Role assumption was denied | the OIDC subject contains numeric owner and repository IDs, not names | trust pinned to the IDs, found by reading the real claim in CloudTrail |
| PR plans failed once a secret existed | refreshing a managed secret value needs `GetSecretValue`, which the read-only plan role must not have | Terraform manages the secret container only |
| The Oregon apply timed out after 20 minutes | the regional secret had no value, so tasks could not start | the value is a per-region prerequisite, and waiting for a steady state made the pipeline fail instead of passing silently |
| The original AWS account closed | its trial ended | everything was rebuilt from this repository using the runbook |

## Known limitations

- One AWS account, so the apply roles are broad. Real production would use an account per environment and scoped policies.
- The load balancer serves HTTP only, because there is no domain or certificate.
- There is no automatic failover between regions. Shifting traffic is manual, and a domain would allow Route 53 failover records.
- Checkov findings are reported but do not block a merge.
- The sample image runs nginx on port 80. There is no data layer, because the service is stateless.

## Running it yourself

1. Follow `docs/runbook-new-account.md` to prepare an AWS account, apply `bootstrap/`, and set the `AWS_ACCOUNT_ID` repository variable. Create the `dev`, `stage` and `prod` GitHub Environments (main branch only, a reviewer on prod).
2. Locally, export a profile and the account guard, then plan any environment:

```
export AWS_PROFILE=<your-profile>
export TF_VAR_aws_account_id=<your-12-digit-account-id>
terraform -chdir=envs/dev/us-east-2 init
terraform -chdir=envs/dev/us-east-2 plan -var-file=dev.tfvars
```

3. Normally you do not apply by hand. Open a pull request and let the pipelines do it.

## Tooling

Terraform `~> 1.16.4` (pinned in `.terraform-version`), AWS provider `~> 5.0`, tflint, gitleaks and pre-commit locally, Checkov in CI, and GitHub Actions on Ubuntu 24.04.

## More

- Design choices and trade-offs: `docs/decisions.md`
- Rebuilding in a new account: `docs/runbook-new-account.md`
- Outputs and screenshots from test windows: `docs/evidence/`