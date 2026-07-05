#!/bin/bash
# Arecanut Auction - AWS Cleanup Script (bash)
# ============================================================================
# Tears down EVERYTHING created by deploy.sh:
#   CloudFront distribution, EC2 API instance, RDS MySQL, S3 buckets, security groups.
# WARNING: irreversible. All data is deleted.
# ============================================================================

set -uo pipefail

# ---------------------------------------------------------------------------
# CONFIGURATION - MUST MATCH deploy.sh
# ---------------------------------------------------------------------------
AWS_REGION="ap-south-1"
RDS_DB_IDENTIFIER="arecanut-mysql-prod"
EC2_TAG_NAME="arecanut-api"
RDS_SG_NAME="arecanut-rds-sg"
EC2_SG_NAME="arecanut-api-sg"
CF_COMMENT="Arecanut Auction"

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
header() { echo -e "\n${RED}========================================${NC}"; echo -e "${RED}$1${NC}"; echo -e "${RED}========================================${NC}\n"; }
step()   { echo -e "\n${YELLOW}> $1${NC}"; }
ok()     { echo -e "  ${GREEN}[ok]${NC} $1"; }
warn()   { echo -e "  ${YELLOW}[warn]${NC} $1"; }

# ---------------------------------------------------------------------------
# CLOUDFRONT (disable, wait for Deployed, delete)
# ---------------------------------------------------------------------------
cleanup_cloudfront() {
  step "Looking for CloudFront distribution ('$CF_COMMENT')..."
  local id
  id=$(aws cloudfront list-distributions \
    --query "DistributionList.Items[?Comment=='$CF_COMMENT'].Id | [0]" --output text 2>/dev/null || true)
  if [ -z "$id" ] || [ "$id" = "None" ]; then warn "No matching CloudFront distribution"; return; fi
  ok "Found distribution $id"

  local enabled etag
  enabled=$(aws cloudfront get-distribution --id "$id" --query 'Distribution.DistributionConfig.Enabled' --output text)
  if [ "$enabled" = "True" ]; then
    step "Disabling distribution (required before delete)..."
    etag=$(aws cloudfront get-distribution-config --id "$id" --query 'ETag' --output text)
    aws cloudfront get-distribution-config --id "$id" --query 'DistributionConfig' --output json > /tmp/cf-config.json
    if command -v python3 >/dev/null 2>&1; then
      python3 -c "import json;p='/tmp/cf-config.json';c=json.load(open(p));c['Enabled']=False;json.dump(c,open(p,'w'))"
    else
      sed -i 's/"Enabled": true/"Enabled": false/' /tmp/cf-config.json
    fi
    aws cloudfront update-distribution --id "$id" --distribution-config file:///tmp/cf-config.json --if-match "$etag" >/dev/null
    ok "Disabled. CloudFront must reach 'Deployed' state before deletion (~15 min)."
  fi

  step "Waiting for distribution to finish deploying, then deleting..."
  local i status
  for i in $(seq 1 60); do
    status=$(aws cloudfront get-distribution --id "$id" --query 'Distribution.Status' --output text 2>/dev/null || true)
    if [ "$status" = "Deployed" ]; then
      etag=$(aws cloudfront get-distribution-config --id "$id" --query 'ETag' --output text)
      if aws cloudfront delete-distribution --id "$id" --if-match "$etag" 2>/dev/null; then
        ok "CloudFront distribution deleted"; return
      fi
    fi
    printf "."; sleep 30
  done
  warn "Distribution disabled but not yet deletable. Re-run cleanup.sh in ~15 min, or delete it in the console."
}

# ---------------------------------------------------------------------------
# EC2
# ---------------------------------------------------------------------------
cleanup_ec2() {
  step "Looking for EC2 instance (tag Name=$EC2_TAG_NAME)..."
  local ids
  ids=$(aws ec2 describe-instances \
    --filters "Name=tag:Name,Values=$EC2_TAG_NAME" "Name=instance-state-name,Values=pending,running,stopping,stopped" \
    --query 'Reservations[].Instances[].InstanceId' --output text --region "$AWS_REGION" 2>/dev/null || true)
  if [ -z "$ids" ]; then warn "No EC2 instance found"; return; fi
  step "Terminating: $ids ..."
  aws ec2 terminate-instances --instance-ids $ids --region "$AWS_REGION" >/dev/null
  aws ec2 wait instance-terminated --instance-ids $ids --region "$AWS_REGION"
  ok "EC2 instance(s) terminated"
}

# ---------------------------------------------------------------------------
# RDS
# ---------------------------------------------------------------------------
cleanup_rds() {
  step "Looking for RDS instance '$RDS_DB_IDENTIFIER'..."
  if ! aws rds describe-db-instances --db-instance-identifier "$RDS_DB_IDENTIFIER" --region "$AWS_REGION" >/dev/null 2>&1; then
    warn "RDS instance not found"; return
  fi
  step "Deleting RDS instance (no final snapshot)..."
  aws rds delete-db-instance --db-instance-identifier "$RDS_DB_IDENTIFIER" \
    --skip-final-snapshot --delete-automated-backups --region "$AWS_REGION" >/dev/null
  step "Waiting for RDS deletion (~5-10 min, needed before security group can be removed)..."
  aws rds wait db-instance-deleted --db-instance-identifier "$RDS_DB_IDENTIFIER" --region "$AWS_REGION"
  ok "RDS instance deleted"
}

# ---------------------------------------------------------------------------
# S3
# ---------------------------------------------------------------------------
cleanup_s3() {
  local acct
  acct=$(aws sts get-caller-identity --query Account --output text --region "$AWS_REGION")
  for bucket in "arecanut-frontend-$acct" "arecanut-deploy-$acct"; do
    step "Checking S3 bucket $bucket..."
    if ! aws s3 ls "s3://$bucket" --region "$AWS_REGION" >/dev/null 2>&1; then warn "$bucket not found"; continue; fi
    aws s3 rm "s3://$bucket" --recursive --region "$AWS_REGION" >/dev/null
    aws s3 rb "s3://$bucket" --region "$AWS_REGION" >/dev/null
    ok "$bucket emptied and deleted"
  done
}

# ---------------------------------------------------------------------------
# SECURITY GROUPS (after EC2 + RDS are gone)
# ---------------------------------------------------------------------------
cleanup_security_groups() {
  for name in "$EC2_SG_NAME" "$RDS_SG_NAME"; do
    step "Deleting security group $name..."
    local gid
    gid=$(aws ec2 describe-security-groups --filters "Name=group-name,Values=$name" \
      --query 'SecurityGroups[0].GroupId' --output text --region "$AWS_REGION" 2>/dev/null || true)
    if [ -z "$gid" ] || [ "$gid" = "None" ]; then warn "$name not found"; continue; fi
    if aws ec2 delete-security-group --group-id "$gid" --region "$AWS_REGION" 2>/dev/null; then
      ok "$name ($gid) deleted"
    else
      warn "$name still in use; re-run cleanup after RDS/EC2 fully gone"
    fi
  done
}

# ---------------------------------------------------------------------------
# MAIN
# ---------------------------------------------------------------------------
header "ARECANUT AUCTION - AWS CLEANUP"
echo -e "${RED}This DELETES all AWS resources created by deploy.sh (irreversible):${NC}"
echo "  - CloudFront distribution ($CF_COMMENT)"
echo "  - EC2 instance (tag $EC2_TAG_NAME)"
echo "  - RDS database ($RDS_DB_IDENTIFIER)"
echo "  - S3 buckets (arecanut-frontend-<account>, arecanut-deploy-<account>)"
echo "  - Security groups ($EC2_SG_NAME, $RDS_SG_NAME)"
echo ""

if [ "${ARECANUT_AUTO_CONFIRM:-}" != "yes" ]; then
  read -r -p "Type 'yes' to delete everything: " confirm
  [ "$confirm" = "yes" ] || { echo "Cancelled."; exit 0; }
fi

command -v aws >/dev/null 2>&1 || { echo -e "${RED}AWS CLI not found.${NC}"; exit 1; }

cleanup_cloudfront   # slow (disable + wait); start first
cleanup_ec2
cleanup_rds
cleanup_s3
cleanup_security_groups

header "CLEANUP FINISHED"
echo -e "${YELLOW}Verify in the console that RDS, EC2, CloudFront, and S3 are gone, and check Billing > Free Tier.${NC}"
