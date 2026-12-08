#!/usr/bin/env bash
# Writes docs/evidence/prod-two-region-window.txt, but only if both regions are healthy.
set -u
out=docs/evidence/prod-two-region-window.txt
tmp=$(mktemp)
fail=0

check_region() {
  local region=$1 suffix=$2
  local name="prod-$suffix"
  local dns tg code
  dns=$(aws elbv2 describe-load-balancers --region "$region" --names "$name" --query 'LoadBalancers[0].DNSName' --output text 2>/dev/null)
  if [ -z "$dns" ] || [ "$dns" = "None" ]; then echo "ALB $name not found in $region" >&2; fail=1; return; fi
  code=$(curl -s -o /dev/null -w "%{http_code}" "http://$dns")
  if [ "$code" != "200" ]; then echo "$region returned HTTP $code" >&2; fail=1; return; fi
  tg=$(aws elbv2 describe-target-groups --region "$region" --names "$name-tg" --query 'TargetGroups[0].TargetGroupArn' --output text)
  {
    echo "=== $region ($name)"
    echo "http status: $code"
    echo "body:"; curl -s "http://$dns" | head -5
    echo "target health:"; aws elbv2 describe-target-health --region "$region" --target-group-arn "$tg" --query 'TargetHealthDescriptions[].TargetHealth.State' --output text
    echo "nat gateways:"; aws ec2 describe-nat-gateways --region "$region" --filter Name=state,Values=available --query 'length(NatGateways)' --output text
    echo "service (running desired rollout):"; aws ecs describe-services --region "$region" --cluster "$name" --services "$name" --query 'services[0].[runningCount,desiredCount,deployments[0].rolloutState]' --output text
  } >> "$tmp"
}

echo "date: $(date -u +%FT%TZ)" > "$tmp"
check_region us-east-2 use2
check_region us-west-2 usw2
if [ "$fail" -ne 0 ]; then echo "Not writing evidence: something is not healthy yet." >&2; exit 1; fi
sed "s/${TF_VAR_aws_account_id}/************/g" "$tmp" > "$out"
cat "$out"
