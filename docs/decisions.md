## 001 Directories per env/region, not workspaces
Why: separate state and blast radius.

## 002 Ohio + Oregon
Why: clean slate vs. the old project, real DR geography.

## 003 Public repo + OIDC
Why: free branch protection and environments; no stored credentials.

## 004 Shared GitHub OIDC provider
Why: AWS allows only one GitHub OIDC provider per account, and the old ECS project already created it. This repo reads it through a data source and never manages it.
Trade-off: if the old project is destroyed, the provider disappears and the roles here stop working until it is recreated.

## 005 Trust policies pin immutable GitHub IDs
Why: the OIDC `sub` claim contains GitHub's numeric owner and repo IDs, not just the names. Names can be reused after a rename or delete (repo-jacking), while IDs cannot. Found by reading the claim in a CloudTrail AssumeRoleWithWebIdentity event after the first role assumption failed.

## 006 Apply roles use AdministratorAccess (practice shortcut)
Why: one AWS account, so scoped per-env policies are not worth the time yet. Separation comes from GitHub Environments (main branch only, reviewer on prod).
Trade-off: the dev role could technically change prod. Production setups use separate accounts per environment and scoped policies. Revisit on Day 18.

## 007 Environments restricted to the main branch
Why: the OIDC subject for an environment job does not include the branch, so AWS cannot tell main from a feature branch. GitHub enforces the branch rule instead, which means only reviewed, merged code can reach the apply roles.

## 008 Non-overlapping CIDRs per env and region
dev 10.10.0.0/16, stage 10.20.0.0/16, prod Ohio 10.30.0.0/16, prod Oregon 10.31.0.0/16.
Why: peering or a transit gateway stays possible later without re-addressing anything.

## 009 NAT mode is an input, chosen per environment
dev none or single, stage single, prod per_az, validated in the module.
Trade-off: one shared NAT is cheap, but an AZ failure cuts egress for every private subnet. One NAT per AZ costs more and survives it. A free S3 gateway endpoint keeps S3 traffic off the NAT.

## 010 Known limits of the PR pipeline
Checkov is report-only for now and gets triaged later. Dependabot PRs skip the plan, because they cannot assume the AWS role, so provider bumps are planned locally before merging. Plan comments are public on a public repo, so account IDs are replaced before posting and secrets must never appear in resource names or outputs.

## 011 One required check, no path filter on the trigger
The workflow runs on every PR and a final gate job fails if any job failed. Skipped plan jobs count as passing.
Why: a required check that is skipped never reports, which would block docs-only PRs forever.

## 012 GitHub Actions pinned to commit SHAs
Tags can be moved by whoever controls an action's repo, a commit SHA cannot. The tag is kept in a comment for readability. Updates come through Dependabot.
Trade-off: version bumps need a reviewed PR instead of happening silently.

## 013 Lint locally and in CI, Checkov in CI only
pre-commit runs fmt, tflint and gitleaks on every commit for fast feedback. CI repeats the checks as the enforcement point, because local hooks can be skipped.
Why Checkov stays CI-only: it is slower to install and noisy on a practice account, so it is not worth blocking commits on.

## 014 ECR: immutable tags, scan on push, lifecycle rules
Immutable tags keep rollbacks reliable, lifecycle rules stop storage cost growing, and force_delete is on except in prod.
Trade-off: no overwriting `latest`, so the pipeline pushes unique tags (git SHA).

## 015 Expensive resources sit behind an enable toggle
The ALB bills hourly, so each env has an enable_alb flag (count on the module call). Turning it on or off is a PR, so the pipeline owns creating and destroying it and nothing is left running by accident.

## 016 ALB is HTTP-only in this practice setup
No domain, so no ACM certificate. Production would terminate TLS on 443 and redirect port 80. The ALB security group allows egress only to the VPC CIDR on the target port, and the ECS security group will accept traffic only from the ALB's.
Trade-off: Checkov flags missing HTTPS, WAF and access logs. Accepted for a short-lived practice resource.

## 017 Separate execution role and task role
The execution role belongs to ECS (pull images, write logs, read secrets at start). The task role is the application's own identity and starts empty.
Why: the app should never inherit permissions that only the platform needs.

## 018 Dev tasks run in private subnets, NAT only during test windows
VPC interface endpoints for ECR and logs cost more per hour than one NAT. So dev keeps nat_mode none and the service off, and a test PR turns both on, with a teardown PR after.
Trade-off: a manual step per test, but nothing bills in between.

## 019 Task egress limited to HTTPS
The service security group allows outbound 443 only, and inbound only from the ALB's security group.
Trade-off: an app that needs other ports needs an explicit rule.

## 020 Secrets: injected by the platform, never stored in the image or repo
The ECS execution role may read exactly one secret ARN. The task definition holds the ARN, not the value. The demo value is generated by Terraform, so it lives in encrypted remote state; real use would set the value out-of-band. Non-prod secrets use a zero recovery window so teardown cycles can recreate the same name.

## 021 Terraform does not manage secret values (supersedes the demo in 020)
The plan role is read-only by design and runs on PR code, so it must not be able to read secret values. Refreshing an aws_secretsmanager_secret_version needs GetSecretValue, which broke every PR plan once the secret existed. Terraform now manages only the secret container. The value is set with put-secret-value before the service is enabled in a new environment.
Trade-off: one manual step per environment, in exchange for keeping secret values out of Terraform state and out of PR runs.

## 022 Moved to a new AWS account
The previous trial account was closed, so everything was rebuilt from code. The state bucket has a new name. The GitHub OIDC provider is now created by bootstrap, because the new account has none (this supersedes 004). Dev started switched off.
Lesson: keep state in a bucket the code can recreate, and capture evidence outside the account.

## 023 No data layer in the practice project
The service is stateless. A multi-region data tier (DynamoDB global tables or Aurora Global) is out of scope. The task role is created empty and ready for a policy.

## 024 Stage and prod pin modules to a git tag, dev floats
Dev uses the local module path and always runs main. Stage and prod reference git tag v1.0.0, so a module change reaches them only when the tag is bumped deliberately.
Trade-off: a release step per module change, in exchange for controlled promotion.

## 025 One reusable apply workflow, chained per environment
terraform-apply-env.yml is called once per environment, with needs ordering dev, then stage (later prod). Each job plans on every push and applies only when the plan has changes. Concurrency queues applies per environment and never cancels one.

## 026 Prod ALB deletion protection is off in the practice project
Real production keeps it on. Here it is a variable set to false, so a teardown PR can destroy a test window. Turning it on is one line in prod.tfvars.

## 027 Prod applies wait for a human
The prod GitHub Environment requires a reviewer and only accepts main. The chain runs dev, stage, then prod, and prod pauses until approved. The prod secret keeps a 30-day recovery window, so it is never part of a test-window toggle.

## 028 Oregon is a second root, not a second provider
envs/prod/us-west-2 is a copy of the Ohio root with its own state, CIDR 10.31.0.0/16 and names ending in usw2. A mistake in one region cannot touch the other.
Trade-off: some duplication between the two roots. Most of the logic stays in the modules.

## 029 ECR replication is configured in the primary region
Ohio replicates prod- repositories to Oregon. Replication only copies images pushed after the rule exists, and each region keeps its own repo defined by the module.

## 030 One combined test window for both regions
A single window across Ohio and Oregon produces the evidence for both and doubles as the failover drill, instead of one window per region.

## 031 Build once, push the same image to each environment's repo
Each push is tagged with the git SHA (immutable tags). Prod images replicate to Oregon. A re-run skips tags that already exist.

## 032 The push role is limited to main and to the three app repos
Trust is pinned to the main branch through the OIDC subject. The policy allows pushes to dev-app, stage-app and prod-app only.

## 033 Deploying an image is a PR that sets image_tag
Rollout goes through the usual plan, approval and apply chain. The tfvars hold only the tag, so no account ID is committed. Rollback is a revert.
Trade-off: the practice image uses nginx on port 80 (master process as root), because a non-root image on 8080 would mean changing port settings in every root.
