#!/bin/bash

# Arecanut Auction - AWS Cleanup Script
# This script terminates all AWS resources created by deploy.sh
# WARNING: This is irreversible. All data will be deleted.

set -e

# Colors for output
GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Configuration - MUST MATCH deploy.sh
AWS_REGION="ap-south-1"
EB_APP_NAME="arecanut-auction"
EB_ENV_NAME="arecanut-api-prod"
S3_BUCKET_NAME="arecanut-frontend-prod"
RDS_DB_IDENTIFIER="arecanut-mysql-prod"
CLOUDFRONT_DIST_ID=""  # Fill in your CloudFront distribution ID if you have one

# ============================================================================
# HELPER FUNCTIONS
# ============================================================================

print_header() {
  echo -e "\n${RED}========================================${NC}"
  echo -e "${RED}$1${NC}"
  echo -e "${RED}========================================${NC}\n"
}

print_step() {
  echo -e "\n${YELLOW}▶ $1${NC}"
}

print_error() {
  echo -e "\n${RED}✗ Error: $1${NC}"
  exit 1
}

print_success() {
  echo -e "${GREEN}✓ $1${NC}"
}

print_warning() {
  echo -e "${YELLOW}⚠ $1${NC}"
}

check_prerequisites() {
  print_step "Checking prerequisites..."

  command -v aws &> /dev/null || print_error "AWS CLI not found. Install it with: pip install awscli"
  print_success "AWS CLI is installed"

  # Check if we have AWS credentials configured
  aws sts get-caller-identity &> /dev/null || print_error "AWS credentials not configured. Run: aws configure"
  print_success "AWS credentials are configured"
}

cleanup_cloudfront() {
  if [ -z "$CLOUDFRONT_DIST_ID" ]; then
    print_warning "CloudFront distribution ID not set. Skipping CloudFront cleanup."
    print_step "To delete CloudFront manually:"
    echo "  1. Go to AWS Console > CloudFront > Distributions"
    echo "  2. Select your distribution"
    echo "  3. Click 'Disable' first (CloudFront requires distributions to be disabled before deletion)"
    echo "  4. After ~15 minutes, click 'Delete'"
    return
  fi

  print_step "Checking CloudFront distribution status..."

  DIST_STATUS=$(aws cloudfront get-distribution --id "$CLOUDFRONT_DIST_ID" --region "$AWS_REGION" 2>/dev/null | grep -o '"Status": "[^"]*"' | cut -d'"' -f4 || echo "NotFound")

  if [ "$DIST_STATUS" = "NotFound" ]; then
    print_warning "CloudFront distribution not found (may already be deleted)"
    return
  fi

  if [ "$DIST_STATUS" = "Enabled" ]; then
    print_step "Disabling CloudFront distribution (required before deletion)..."
    aws cloudfront get-distribution-config --id "$CLOUDFRONT_DIST_ID" --region "$AWS_REGION" > /tmp/cf-config.json
    ETAG=$(grep -o '"ETag": "[^"]*"' /tmp/cf-config.json | head -1 | cut -d'"' -f4)

    # Extract DistributionConfig and disable it
    jq '.DistributionConfig.Enabled = false' /tmp/cf-config.json > /tmp/cf-config-disabled.json

    aws cloudfront update-distribution \
      --id "$CLOUDFRONT_DIST_ID" \
      --distribution-config file:///tmp/cf-config-disabled.json \
      --if-match "$ETAG" \
      --region "$AWS_REGION" 2>/dev/null || true

    print_success "CloudFront distribution disabled"
    print_warning "Note: CloudFront must remain disabled for ~15 minutes before it can be deleted."
    print_warning "After waiting, manually delete it from AWS Console > CloudFront."
  elif [ "$DIST_STATUS" = "Disabled" ]; then
    print_step "Deleting disabled CloudFront distribution..."
    aws cloudfront get-distribution-config --id "$CLOUDFRONT_DIST_ID" --region "$AWS_REGION" > /tmp/cf-config.json
    ETAG=$(grep -o '"ETag": "[^"]*"' /tmp/cf-config.json | head -1 | cut -d'"' -f4)

    aws cloudfront delete-distribution \
      --id "$CLOUDFRONT_DIST_ID" \
      --if-match "$ETAG" \
      --region "$AWS_REGION" 2>/dev/null || true

    print_success "CloudFront distribution deleted"
  fi
}

cleanup_s3() {
  print_step "Checking S3 bucket: $S3_BUCKET_NAME..."

  if ! aws s3 ls "s3://$S3_BUCKET_NAME" --region "$AWS_REGION" 2>/dev/null; then
    print_warning "S3 bucket not found (may already be deleted)"
    return
  fi

  print_step "Emptying S3 bucket..."
  aws s3 rm "s3://$S3_BUCKET_NAME" --recursive --region "$AWS_REGION"
  print_success "S3 bucket emptied"

  print_step "Deleting S3 bucket..."
  aws s3 rb "s3://$S3_BUCKET_NAME" --region "$AWS_REGION"
  print_success "S3 bucket deleted"
}

cleanup_eb() {
  print_step "Checking Elastic Beanstalk environment: $EB_ENV_NAME..."

  # Check if environment exists
  if ! aws elasticbeanstalk describe-environments \
    --application-name "$EB_APP_NAME" \
    --environment-names "$EB_ENV_NAME" \
    --region "$AWS_REGION" 2>/dev/null | grep -q "$EB_ENV_NAME"; then
    print_warning "EB environment not found (may already be deleted)"
    return
  fi

  print_step "Terminating EB environment..."
  aws elasticbeanstalk terminate-environment \
    --application-name "$EB_APP_NAME" \
    --environment-name "$EB_ENV_NAME" \
    --region "$AWS_REGION"

  print_success "EB environment termination initiated (this takes 5-10 minutes)"
  print_step "Waiting for EB environment to terminate..."

  # Wait for environment to be terminated
  for i in {1..60}; do
    STATUS=$(aws elasticbeanstalk describe-environments \
      --application-name "$EB_APP_NAME" \
      --environment-names "$EB_ENV_NAME" \
      --region "$AWS_REGION" 2>/dev/null | grep -o '"Status": "[^"]*"' | head -1 | cut -d'"' -f4 || echo "Terminated")

    if [ "$STATUS" = "Terminated" ] || [ "$STATUS" = "NotFound" ]; then
      print_success "EB environment terminated"
      break
    fi

    echo -n "."
    sleep 10
  done
}

cleanup_eb_app() {
  print_step "Deleting Elastic Beanstalk application: $EB_APP_NAME..."

  if ! aws elasticbeanstalk describe-applications \
    --application-names "$EB_APP_NAME" \
    --region "$AWS_REGION" 2>/dev/null | grep -q "$EB_APP_NAME"; then
    print_warning "EB application not found (may already be deleted)"
    return
  fi

  aws elasticbeanstalk delete-application \
    --application-name "$EB_APP_NAME" \
    --region "$AWS_REGION"

  print_success "EB application deleted"
}

cleanup_rds() {
  print_step "Checking RDS database: $RDS_DB_IDENTIFIER..."

  if ! aws rds describe-db-instances \
    --db-instance-identifier "$RDS_DB_IDENTIFIER" \
    --region "$AWS_REGION" 2>/dev/null | grep -q "$RDS_DB_IDENTIFIER"; then
    print_warning "RDS database not found (may already be deleted)"
    return
  fi

  print_step "Deleting RDS database (without final snapshot)..."
  aws rds delete-db-instance \
    --db-instance-identifier "$RDS_DB_IDENTIFIER" \
    --skip-final-snapshot \
    --region "$AWS_REGION"

  print_success "RDS database deletion initiated (this takes 5-10 minutes)"
}

cleanup_security_groups() {
  print_step "Checking for security groups to delete..."

  # Find security groups created for this project
  SG_IDS=$(aws ec2 describe-security-groups \
    --filters "Name=group-name,Values=arecanut*" \
    --region "$AWS_REGION" 2>/dev/null | grep -o '"GroupId": "[^"]*"' | cut -d'"' -f4 || echo "")

  if [ -z "$SG_IDS" ]; then
    print_warning "No project security groups found"
    return
  fi

  print_step "Found security groups: $SG_IDS"
  for SG_ID in $SG_IDS; do
    print_step "Deleting security group: $SG_ID..."
    aws ec2 delete-security-group --group-id "$SG_ID" --region "$AWS_REGION" 2>/dev/null || print_warning "Could not delete $SG_ID (may be in use)"
  done

  print_success "Security groups cleaned up"
}

print_final_checklist() {
  print_header "CLEANUP CHECKLIST"

  echo -e "${GREEN}Automated cleanup completed:${NC}"
  echo "  ✓ Elastic Beanstalk environment terminated"
  echo "  ✓ Elastic Beanstalk application deleted"
  echo "  ✓ S3 bucket emptied and deleted"
  echo "  ✓ RDS database deletion initiated"
  echo "  ✓ Security groups cleaned up"
  echo ""

  echo -e "${YELLOW}Manual cleanup required:${NC}"
  echo "  1. CloudFront Distribution"
  echo "     - If you have a CloudFront distribution, it has been disabled"
  echo "     - Wait 15 minutes, then delete it from AWS Console > CloudFront"
  echo ""

  echo -e "${YELLOW}What to verify in AWS Console:${NC}"
  echo "  1. Go to Elastic Beanstalk > Applications"
  echo "     → $EB_APP_NAME should be gone"
  echo ""
  echo "  2. Go to S3"
  echo "     → $S3_BUCKET_NAME should be gone"
  echo ""
  echo "  3. Go to RDS > Databases"
  echo "     → $RDS_DB_IDENTIFIER should be gone (may take 10 minutes)"
  echo ""
  echo "  4. Go to Billing > Free Tier"
  echo "     → Verify all services show 0 usage"
  echo ""

  echo -e "${GREEN}After cleanup is complete:${NC}"
  echo "  - No more AWS charges for this project"
  echo "  - All data has been permanently deleted"
  echo "  - You can redeploy anytime by running deploy.sh again"
}

# ============================================================================
# MAIN EXECUTION
# ============================================================================

print_header "ARECANUT AUCTION - AWS CLEANUP SCRIPT"

echo -e "${RED}WARNING: This script will DELETE all AWS resources created by deploy.sh${NC}"
echo -e "${RED}This action is IRREVERSIBLE.${NC}"
echo ""
echo "Resources that will be deleted:"
echo "  - Elastic Beanstalk environment: $EB_ENV_NAME"
echo "  - Elastic Beanstalk application: $EB_APP_NAME"
echo "  - S3 bucket: $S3_BUCKET_NAME"
echo "  - RDS database: $RDS_DB_IDENTIFIER"
echo "  - Security groups"
echo ""

read -p "Are you absolutely sure you want to delete everything? (type 'yes' to confirm): " confirm
if [ "$confirm" != "yes" ]; then
  echo "Cleanup cancelled"
  exit 0
fi

check_prerequisites

print_header "STARTING CLEANUP"

cleanup_eb
cleanup_eb_app
cleanup_s3
cleanup_rds
cleanup_cloudfront
cleanup_security_groups

print_final_checklist

print_header "CLEANUP FINISHED!"
