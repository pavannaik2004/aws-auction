# Arecanut Auction - AWS Cleanup Script (PowerShell)
# This script terminates all AWS resources created by deploy.ps1
# WARNING: This is irreversible. All data will be deleted.

# Configuration - MUST MATCH deploy.ps1
$AWS_REGION = "ap-south-1"
$EB_APP_NAME = "arecanut-auction"
$EB_ENV_NAME = "arecanut-api-prod"
$S3_BUCKET_NAME = "arecanut-frontend-prod"
$RDS_DB_IDENTIFIER = "arecanut-mysql-prod"
$CLOUDFRONT_DIST_ID = ""  # Fill in your CloudFront distribution ID if you have one

# ============================================================================
# HELPER FUNCTIONS
# ============================================================================

function Write-Header {
  param([string]$Message)
  Write-Host "`n========================================" -ForegroundColor Red
  Write-Host $Message -ForegroundColor Red
  Write-Host "========================================`n" -ForegroundColor Red
}

function Write-Step {
  param([string]$Message)
  Write-Host "`n▶ $Message" -ForegroundColor Yellow
}

function Write-Success {
  param([string]$Message)
  Write-Host "✓ $Message" -ForegroundColor Green
}

function Write-Warning {
  param([string]$Message)
  Write-Host "⚠ $Message" -ForegroundColor Yellow
}

function Write-Error {
  param([string]$Message)
  Write-Host "`n✗ Error: $Message" -ForegroundColor Red
  exit 1
}

function Check-Prerequisites {
  Write-Step "Checking prerequisites..."

  $awsCli = Get-Command aws -ErrorAction SilentlyContinue
  if (-not $awsCli) {
    Write-Error "AWS CLI not found. Install it with: pip install awscli"
  }
  Write-Success "AWS CLI is installed"

  try {
    $null = aws sts get-caller-identity --region $AWS_REGION
  } catch {
    Write-Error "AWS credentials not configured. Run: aws configure"
  }
  Write-Success "AWS credentials are configured"
}

function Cleanup-CloudFront {
  if ([string]::IsNullOrEmpty($CLOUDFRONT_DIST_ID)) {
    Write-Warning "CloudFront distribution ID not set. Skipping CloudFront cleanup."
    Write-Step "To delete CloudFront manually:"
    Write-Host "  1. Go to AWS Console > CloudFront > Distributions"
    Write-Host "  2. Select your distribution"
    Write-Host "  3. Click 'Disable' first"
    Write-Host "  4. After ~15 minutes, click 'Delete'"
    return
  }

  Write-Step "Checking CloudFront distribution status..."

  $distribution = aws cloudfront get-distribution --id $CLOUDFRONT_DIST_ID --region $AWS_REGION 2>$null | ConvertFrom-Json

  if (-not $distribution) {
    Write-Warning "CloudFront distribution not found (may already be deleted)"
    return
  }

  $status = $distribution.Distribution.Status

  if ($status -eq "Enabled") {
    Write-Step "Disabling CloudFront distribution (required before deletion)..."

    $distConfig = aws cloudfront get-distribution-config --id $CLOUDFRONT_DIST_ID --region $AWS_REGION | ConvertFrom-Json
    $etag = $distConfig.ETag
    $distConfig.DistributionConfig.Enabled = $false

    $configJson = $distConfig.DistributionConfig | ConvertTo-Json -Depth 10
    $configJson | Out-File -FilePath "$env:TEMP\cf-config.json" -Encoding UTF8

    aws cloudfront update-distribution `
      --id $CLOUDFRONT_DIST_ID `
      --distribution-config file://`"$env:TEMP\cf-config.json`" `
      --if-match $etag `
      --region $AWS_REGION 2>$null | Out-Null

    Write-Success "CloudFront distribution disabled"
    Write-Warning "Note: CloudFront must remain disabled for ~15 minutes before it can be deleted."
    Write-Warning "After waiting, manually delete it from AWS Console > CloudFront."
  } elseif ($status -eq "Disabled") {
    Write-Step "Deleting disabled CloudFront distribution..."

    $distConfig = aws cloudfront get-distribution-config --id $CLOUDFRONT_DIST_ID --region $AWS_REGION | ConvertFrom-Json
    $etag = $distConfig.ETag

    aws cloudfront delete-distribution `
      --id $CLOUDFRONT_DIST_ID `
      --if-match $etag `
      --region $AWS_REGION 2>$null | Out-Null

    Write-Success "CloudFront distribution deleted"
  }
}

function Cleanup-S3 {
  Write-Step "Checking S3 bucket: $S3_BUCKET_NAME..."

  $bucketExists = aws s3 ls "s3://$S3_BUCKET_NAME" --region $AWS_REGION 2>$null

  if (-not $bucketExists) {
    Write-Warning "S3 bucket not found (may already be deleted)"
    return
  }

  Write-Step "Emptying S3 bucket..."
  aws s3 rm "s3://$S3_BUCKET_NAME" --recursive --region $AWS_REGION
  Write-Success "S3 bucket emptied"

  Write-Step "Deleting S3 bucket..."
  aws s3 rb "s3://$S3_BUCKET_NAME" --region $AWS_REGION
  Write-Success "S3 bucket deleted"
}

function Cleanup-EB {
  Write-Step "Checking Elastic Beanstalk environment: $EB_ENV_NAME..."

  $environment = aws elasticbeanstalk describe-environments `
    --application-name $EB_APP_NAME `
    --environment-names $EB_ENV_NAME `
    --region $AWS_REGION 2>$null | ConvertFrom-Json

  if (-not $environment.Environments -or $environment.Environments.Count -eq 0) {
    Write-Warning "EB environment not found (may already be deleted)"
    return
  }

  Write-Step "Terminating EB environment..."
  aws elasticbeanstalk terminate-environment `
    --application-name $EB_APP_NAME `
    --environment-name $EB_ENV_NAME `
    --region $AWS_REGION

  Write-Success "EB environment termination initiated (this takes 5-10 minutes)"
  Write-Step "Waiting for EB environment to terminate..."

  $maxAttempts = 60
  $attempt = 0

  while ($attempt -lt $maxAttempts) {
    $status = aws elasticbeanstalk describe-environments `
      --application-name $EB_APP_NAME `
      --environment-names $EB_ENV_NAME `
      --region $AWS_REGION 2>$null | ConvertFrom-Json | Select-Object -ExpandProperty Environments | Select-Object -ExpandProperty Status

    if ($status -eq "Terminated" -or -not $status) {
      Write-Success "EB environment terminated"
      break
    }

    Write-Host -NoNewline "."
    Start-Sleep -Seconds 10
    $attempt++
  }
}

function Cleanup-EB-App {
  Write-Step "Deleting Elastic Beanstalk application: $EB_APP_NAME..."

  $app = aws elasticbeanstalk describe-applications `
    --application-names $EB_APP_NAME `
    --region $AWS_REGION 2>$null | ConvertFrom-Json

  if (-not $app.Applications -or $app.Applications.Count -eq 0) {
    Write-Warning "EB application not found (may already be deleted)"
    return
  }

  aws elasticbeanstalk delete-application `
    --application-name $EB_APP_NAME `
    --region $AWS_REGION

  Write-Success "EB application deleted"
}

function Cleanup-RDS {
  Write-Step "Checking RDS database: $RDS_DB_IDENTIFIER..."

  $database = aws rds describe-db-instances `
    --db-instance-identifier $RDS_DB_IDENTIFIER `
    --region $AWS_REGION 2>$null | ConvertFrom-Json

  if (-not $database.DBInstances -or $database.DBInstances.Count -eq 0) {
    Write-Warning "RDS database not found (may already be deleted)"
    return
  }

  Write-Step "Deleting RDS database (without final snapshot)..."
  aws rds delete-db-instance `
    --db-instance-identifier $RDS_DB_IDENTIFIER `
    --skip-final-snapshot `
    --region $AWS_REGION

  Write-Success "RDS database deletion initiated (this takes 5-10 minutes)"
}

function Cleanup-SecurityGroups {
  Write-Step "Checking for security groups to delete..."

  $sgs = aws ec2 describe-security-groups `
    --filters "Name=group-name,Values=arecanut*" `
    --region $AWS_REGION 2>$null | ConvertFrom-Json

  if (-not $sgs.SecurityGroups -or $sgs.SecurityGroups.Count -eq 0) {
    Write-Warning "No project security groups found"
    return
  }

  Write-Step "Found security groups"
  foreach ($sg in $sgs.SecurityGroups) {
    Write-Step "Deleting security group: $($sg.GroupId)..."
    aws ec2 delete-security-group --group-id $sg.GroupId --region $AWS_REGION 2>$null | Out-Null
  }

  Write-Success "Security groups cleaned up"
}

function Print-FinalChecklist {
  Write-Header "CLEANUP CHECKLIST"

  Write-Host "Automated cleanup completed:" -ForegroundColor Green
  Write-Host "  ✓ Elastic Beanstalk environment terminated"
  Write-Host "  ✓ Elastic Beanstalk application deleted"
  Write-Host "  ✓ S3 bucket emptied and deleted"
  Write-Host "  ✓ RDS database deletion initiated"
  Write-Host "  ✓ Security groups cleaned up"
  Write-Host ""

  Write-Host "Manual cleanup required:" -ForegroundColor Yellow
  Write-Host "  1. CloudFront Distribution"
  Write-Host "     - If you have a CloudFront distribution, it has been disabled"
  Write-Host "     - Wait 15 minutes, then delete it from AWS Console > CloudFront"
  Write-Host ""

  Write-Host "What to verify in AWS Console:" -ForegroundColor Yellow
  Write-Host "  1. Go to Elastic Beanstalk > Applications"
  Write-Host "     → $EB_APP_NAME should be gone"
  Write-Host ""
  Write-Host "  2. Go to S3"
  Write-Host "     → $S3_BUCKET_NAME should be gone"
  Write-Host ""
  Write-Host "  3. Go to RDS > Databases"
  Write-Host "     → $RDS_DB_IDENTIFIER should be gone (may take 10 minutes)"
  Write-Host ""
  Write-Host "  4. Go to Billing > Free Tier"
  Write-Host "     → Verify all services show 0 usage"
  Write-Host ""

  Write-Host "After cleanup is complete:" -ForegroundColor Green
  Write-Host "  - No more AWS charges for this project"
  Write-Host "  - All data has been permanently deleted"
  Write-Host "  - You can redeploy anytime by running deploy.ps1 again"
}

# ============================================================================
# MAIN EXECUTION
# ============================================================================

Write-Header "ARECANUT AUCTION - AWS CLEANUP SCRIPT"

Write-Host "WARNING: This script will DELETE all AWS resources created by deploy.ps1" -ForegroundColor Red
Write-Host "This action is IRREVERSIBLE." -ForegroundColor Red
Write-Host ""
Write-Host "Resources that will be deleted:"
Write-Host "  - Elastic Beanstalk environment: $EB_ENV_NAME"
Write-Host "  - Elastic Beanstalk application: $EB_APP_NAME"
Write-Host "  - S3 bucket: $S3_BUCKET_NAME"
Write-Host "  - RDS database: $RDS_DB_IDENTIFIER"
Write-Host "  - Security groups"
Write-Host ""

$confirm = Read-Host "Are you absolutely sure you want to delete everything? (type 'yes' to confirm)"
if ($confirm -ne "yes") {
  Write-Host "Cleanup cancelled"
  exit 0
}

Check-Prerequisites

Write-Header "STARTING CLEANUP"

Cleanup-EB
Cleanup-EB-App
Cleanup-S3
Cleanup-RDS
Cleanup-CloudFront
Cleanup-SecurityGroups

Print-FinalChecklist

Write-Header "CLEANUP FINISHED!"
