# Arecanut Auction - AWS Cleanup Script (PowerShell)
# ============================================================================
# Tears down EVERYTHING created by deploy.ps1:
#   CloudFront distribution, EC2 API instance, RDS MySQL, S3 buckets, security groups.
# WARNING: irreversible. All data is deleted.
# ============================================================================

$ErrorActionPreference = "Continue"

# ---------------------------------------------------------------------------
# CONFIGURATION - MUST MATCH deploy.ps1
# ---------------------------------------------------------------------------
$AWS_REGION         = "ap-south-1"
$RDS_DB_IDENTIFIER  = "arecanut-mysql-prod"
$EC2_TAG_NAME       = "arecanut-api"
$RDS_SG_NAME        = "arecanut-rds-sg"
$EC2_SG_NAME        = "arecanut-api-sg"
$CF_COMMENT         = "Arecanut Auction"     # used to find the distribution

# ---------------------------------------------------------------------------
# HELPERS
# ---------------------------------------------------------------------------
function Write-Header { param([string]$m) Write-Host "`n========================================" -ForegroundColor Red; Write-Host $m -ForegroundColor Red; Write-Host "========================================`n" -ForegroundColor Red }
function Write-Step   { param([string]$m) Write-Host "`n> $m" -ForegroundColor Yellow }
function Write-Ok     { param([string]$m) Write-Host "  [ok] $m" -ForegroundColor Green }
function Write-Warn   { param([string]$m) Write-Host "  [warn] $m" -ForegroundColor DarkYellow }

function Invoke-AwsJson {
  param([string[]]$AwsArgs)
  $out = & aws @AwsArgs 2>$null
  if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($out)) { return $null }
  return ($out | ConvertFrom-Json)
}

# ---------------------------------------------------------------------------
# CLOUDFRONT
# ---------------------------------------------------------------------------
function Cleanup-CloudFront {
  Write-Step "Looking for CloudFront distribution ('$CF_COMMENT')..."
  $list = Invoke-AwsJson @("cloudfront","list-distributions")
  if (-not $list -or -not $list.DistributionList.Items) { Write-Warn "No CloudFront distributions found"; return }
  $dist = $list.DistributionList.Items | Where-Object { $_.Comment -eq $CF_COMMENT } | Select-Object -First 1
  if (-not $dist) { Write-Warn "No matching CloudFront distribution"; return }

  $id = $dist.Id
  Write-Ok "Found distribution $id"

  # Fetch current config + ETag
  $cfgRaw = & aws cloudfront get-distribution-config --id $id 2>$null | ConvertFrom-Json
  $etag = $cfgRaw.ETag

  if ($cfgRaw.DistributionConfig.Enabled -eq $true) {
    Write-Step "Disabling distribution (required before delete)..."
    $cfgRaw.DistributionConfig.Enabled = $false
    $tmp = Join-Path $env:TEMP "cf-disable.json"
    ($cfgRaw.DistributionConfig | ConvertTo-Json -Depth 30) | Out-File -FilePath $tmp -Encoding utf8
    $upd = & aws cloudfront update-distribution --id $id --distribution-config "file://$tmp" --if-match $etag 2>$null | ConvertFrom-Json
    $etag = $upd.ETag
    Write-Ok "Disabled. CloudFront must reach 'Deployed' state before deletion (~15 min)."
  }

  Write-Step "Waiting for distribution to finish deploying, then deleting..."
  for ($i = 0; $i -lt 60; $i++) {
    $d = Invoke-AwsJson @("cloudfront","get-distribution","--id",$id)
    if ($d -and $d.Distribution.Status -eq "Deployed" -and $d.Distribution.DistributionConfig.Enabled -eq $false) {
      $etag = (& aws cloudfront get-distribution-config --id $id 2>$null | ConvertFrom-Json).ETag
      & aws cloudfront delete-distribution --id $id --if-match $etag 2>$null | Out-Null
      if ($LASTEXITCODE -eq 0) { Write-Ok "CloudFront distribution deleted"; return }
    }
    Write-Host "." -NoNewline; Start-Sleep -Seconds 30
  }
  Write-Warn "Distribution disabled but not yet deletable. Re-run cleanup.ps1 in ~15 min, or delete it in the console."
}

# ---------------------------------------------------------------------------
# EC2
# ---------------------------------------------------------------------------
function Cleanup-EC2 {
  Write-Step "Looking for EC2 instance (tag Name=$EC2_TAG_NAME)..."
  $r = Invoke-AwsJson @("ec2","describe-instances","--filters","Name=tag:Name,Values=$EC2_TAG_NAME","Name=instance-state-name,Values=pending,running,stopping,stopped","--region",$AWS_REGION)
  $ids = @()
  if ($r) { foreach ($res in $r.Reservations) { foreach ($inst in $res.Instances) { $ids += $inst.InstanceId } } }
  if ($ids.Count -eq 0) { Write-Warn "No running EC2 instance found"; return }

  Write-Step "Terminating: $($ids -join ', ')..."
  & aws ec2 terminate-instances --instance-ids $ids --region $AWS_REGION | Out-Null
  & aws ec2 wait instance-terminated --instance-ids $ids --region $AWS_REGION
  Write-Ok "EC2 instance(s) terminated"
}

# ---------------------------------------------------------------------------
# RDS
# ---------------------------------------------------------------------------
function Cleanup-RDS {
  Write-Step "Looking for RDS instance '$RDS_DB_IDENTIFIER'..."
  $db = Invoke-AwsJson @("rds","describe-db-instances","--db-instance-identifier",$RDS_DB_IDENTIFIER,"--region",$AWS_REGION)
  if (-not $db) { Write-Warn "RDS instance not found"; return }

  Write-Step "Deleting RDS instance (no final snapshot)..."
  & aws rds delete-db-instance --db-instance-identifier $RDS_DB_IDENTIFIER --skip-final-snapshot --delete-automated-backups --region $AWS_REGION | Out-Null
  Write-Step "Waiting for RDS deletion (~5-10 min, needed before security group can be removed)..."
  & aws rds wait db-instance-deleted --db-instance-identifier $RDS_DB_IDENTIFIER --region $AWS_REGION
  Write-Ok "RDS instance deleted"
}

# ---------------------------------------------------------------------------
# S3
# ---------------------------------------------------------------------------
function Cleanup-S3 {
  $id = Invoke-AwsJson @("sts","get-caller-identity","--region",$AWS_REGION)
  $acct = $id.Account
  foreach ($bucket in @("arecanut-frontend-$acct","arecanut-deploy-$acct")) {
    Write-Step "Checking S3 bucket $bucket..."
    $exists = & aws s3 ls "s3://$bucket" --region $AWS_REGION 2>$null
    if (-not $exists) { Write-Warn "$bucket not found"; continue }
    & aws s3 rm "s3://$bucket" --recursive --region $AWS_REGION | Out-Null
    & aws s3 rb "s3://$bucket" --region $AWS_REGION | Out-Null
    Write-Ok "$bucket emptied and deleted"
  }
}

# ---------------------------------------------------------------------------
# SECURITY GROUPS (after EC2 + RDS are gone)
# ---------------------------------------------------------------------------
function Cleanup-SecurityGroups {
  foreach ($name in @($EC2_SG_NAME,$RDS_SG_NAME)) {
    Write-Step "Deleting security group $name..."
    $sg = Invoke-AwsJson @("ec2","describe-security-groups","--filters","Name=group-name,Values=$name","--region",$AWS_REGION)
    if (-not $sg -or $sg.SecurityGroups.Count -eq 0) { Write-Warn "$name not found"; continue }
    $gid = $sg.SecurityGroups[0].GroupId
    & aws ec2 delete-security-group --group-id $gid --region $AWS_REGION 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) { Write-Ok "$name ($gid) deleted" } else { Write-Warn "$name still in use; re-run cleanup after RDS/EC2 fully gone" }
  }
}

# ---------------------------------------------------------------------------
# MAIN
# ---------------------------------------------------------------------------
Write-Header "ARECANUT AUCTION - AWS CLEANUP"
Write-Host "This DELETES all AWS resources created by deploy.ps1 (irreversible):" -ForegroundColor Red
Write-Host "  - CloudFront distribution ($CF_COMMENT)"
Write-Host "  - EC2 instance (tag $EC2_TAG_NAME)"
Write-Host "  - RDS database ($RDS_DB_IDENTIFIER)"
Write-Host "  - S3 buckets (arecanut-frontend-<account>, arecanut-deploy-<account>)"
Write-Host "  - Security groups ($EC2_SG_NAME, $RDS_SG_NAME)"
Write-Host ""

if ($env:ARECANUT_AUTO_CONFIRM -ne "yes") {
  $confirm = Read-Host "Type 'yes' to delete everything"
  if ($confirm -ne "yes") { Write-Host "Cancelled."; exit 0 }
}

if (-not (Get-Command aws -ErrorAction SilentlyContinue)) { Write-Host "AWS CLI not found." -ForegroundColor Red; exit 1 }

Cleanup-CloudFront   # slow (disable + wait); start first
Cleanup-EC2
Cleanup-RDS
Cleanup-S3
Cleanup-SecurityGroups

Write-Header "CLEANUP FINISHED"
Write-Host "Verify in the console that RDS, EC2, CloudFront, and S3 are gone, and check Billing > Free Tier." -ForegroundColor Yellow
