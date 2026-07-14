# Arecanut Auction - Single-Script AWS Deployment (PowerShell, aws-CLI only)
# ============================================================================
# Creates EVERYTHING in one run using ONLY the aws CLI (no eb CLI, no pip):
#   1. RDS MySQL database        (+ security group)
#   2. EC2 instance running the Node API   (code delivered via S3 pre-signed URL)
#   3. S3 bucket (React frontend, static website)
#   4. CloudFront distribution   (HTTPS CDN;  /api/* -> EC2,  everything else -> S3)
#
# Prerequisites: AWS CLI installed & configured (aws configure), Node.js + npm.
# Tear everything down afterwards with: .\cleanup.ps1
# ============================================================================

$ErrorActionPreference = "Stop"

# ---------------------------------------------------------------------------
# CONFIGURATION
# ---------------------------------------------------------------------------
$AWS_REGION           = "ap-south-1"

# RDS
$RDS_DB_IDENTIFIER    = "arecanut-mysql-prod"    # MUST match cleanup.ps1
$RDS_SG_NAME          = "arecanut-rds-sg"
$RDS_INSTANCE_CLASS   = "db.t3.micro"
$RDS_STORAGE_GB       = 20
$DB_NAME              = "arecanut_auction"
$DB_USER              = "arecanutadmin"
$DB_PASSWORD          = "adminadmin"              # memorable password for the demo (RDS min 8 chars)
$DB_PORT              = "3306"

# EC2 (backend API)
$EC2_SG_NAME          = "arecanut-api-sg"
$EC2_INSTANCE_TYPE    = "t3.micro"
$EC2_TAG_NAME         = "arecanut-api"
$API_PORT             = 5000

# Secrets / third-party
$JWT_SECRET           = ""                        # auto-generated if empty
$CLOUDINARY_CLOUD_NAME = "drv6dcmld"
$CLOUDINARY_API_KEY    = "897511882144846"
$CLOUDINARY_API_SECRET = "oGHbt3uNzjanrvagDfsj_whH5rc"   # NOTE: rotate these; they are committed to git

# ---------------------------------------------------------------------------
# HELPERS
# ---------------------------------------------------------------------------
function Write-Header { param([string]$m) Write-Host "`n========================================" -ForegroundColor Green; Write-Host $m -ForegroundColor Green; Write-Host "========================================`n" -ForegroundColor Green }
function Write-Step   { param([string]$m) Write-Host "`n> $m" -ForegroundColor Yellow }
function Write-Ok     { param([string]$m) Write-Host "  [ok] $m" -ForegroundColor Green }
function Die          { param([string]$m) Write-Host "`n[ERROR] $m" -ForegroundColor Red; exit 1 }

function Invoke-AwsJson {
  # Runs an aws CLI call and returns parsed JSON (or $null). Args passed as array.
  param([string[]]$AwsArgs)
  $out = & aws @AwsArgs 2>$null
  if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($out)) { return $null }
  return ($out | ConvertFrom-Json)
}

function New-RandomAlnum {
  param([int]$Length = 20)
  $bytes = New-Object byte[] ($Length * 2)
  [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
  $s = [System.Convert]::ToBase64String($bytes) -replace '[^a-zA-Z0-9]', ''
  return $s.Substring(0, $Length)
}

# ---------------------------------------------------------------------------
# PREREQUISITES
# ---------------------------------------------------------------------------
function Check-Prerequisites {
  Write-Step "Checking prerequisites..."
  if (-not (Get-Command aws  -ErrorAction SilentlyContinue)) { Die "AWS CLI not found. Install it and run 'aws configure'." }
  if (-not (Get-Command node -ErrorAction SilentlyContinue)) { Die "Node.js not found. Install Node 18+." }
  $id = Invoke-AwsJson @("sts","get-caller-identity","--region",$AWS_REGION)
  if (-not $id) { Die "AWS credentials not configured. Run 'aws configure'." }
  $script:ACCOUNT_ID = $id.Account
  Write-Ok "AWS account $script:ACCOUNT_ID, region $AWS_REGION"

  # Bucket names must be globally unique -> suffix with account id
  $script:FRONTEND_BUCKET = "arecanut-frontend-$script:ACCOUNT_ID"
  $script:CODE_BUCKET     = "arecanut-deploy-$script:ACCOUNT_ID"
}

# ---------------------------------------------------------------------------
# STEP 1: RDS MYSQL
# ---------------------------------------------------------------------------
function Provision-Database {
  Write-Header "STEP 1/4: RDS MYSQL DATABASE"

  $existing = Invoke-AwsJson @("rds","describe-db-instances","--db-instance-identifier",$RDS_DB_IDENTIFIER,"--region",$AWS_REGION)
  if ($existing) {
    $script:DB_HOST = $existing.DBInstances[0].Endpoint.Address
    Write-Ok "RDS already exists -> $script:DB_HOST"
    return
  }

  Write-Step "Creating RDS security group '$RDS_SG_NAME'..."
  $sg = Invoke-AwsJson @("ec2","describe-security-groups","--filters","Name=group-name,Values=$RDS_SG_NAME","--region",$AWS_REGION)
  if ($sg -and $sg.SecurityGroups.Count -gt 0) {
    $rdsSgId = $sg.SecurityGroups[0].GroupId
    Write-Ok "Reusing security group $rdsSgId"
  } else {
    $rdsSgId = (& aws ec2 create-security-group --group-name $RDS_SG_NAME --description "Arecanut RDS MySQL" --vpc-id $script:VPC_ID --query "GroupId" --output text --region $AWS_REGION)
    # Demo simplicity: allow MySQL from anywhere. Lock this down for production.
    & aws ec2 authorize-security-group-ingress --group-id $rdsSgId --protocol tcp --port 3306 --cidr 0.0.0.0/0 --region $AWS_REGION | Out-Null
    Write-Ok "Created security group $rdsSgId (port 3306 open)"
  }
  $script:RDS_SG_ID = $rdsSgId

  Write-Step "Creating RDS MySQL instance (this takes ~10 minutes)..."
  & aws rds create-db-instance `
    --db-instance-identifier $RDS_DB_IDENTIFIER `
    --db-instance-class $RDS_INSTANCE_CLASS `
    --engine mysql `
    --master-username $DB_USER `
    --master-user-password $DB_PASSWORD `
    --allocated-storage $RDS_STORAGE_GB `
    --db-name $DB_NAME `
    --vpc-security-group-ids $rdsSgId `
    --publicly-accessible `
    --backup-retention-period 0 `
    --no-multi-az `
    --region $AWS_REGION | Out-Null
  if ($LASTEXITCODE -ne 0) { Die "RDS creation failed (check IAM permissions for rds:CreateDBInstance)." }

  Write-Step "Waiting for RDS to become available..."
  & aws rds wait db-instance-available --db-instance-identifier $RDS_DB_IDENTIFIER --region $AWS_REGION
  $d = Invoke-AwsJson @("rds","describe-db-instances","--db-instance-identifier",$RDS_DB_IDENTIFIER,"--region",$AWS_REGION)
  $script:DB_HOST = $d.DBInstances[0].Endpoint.Address
  Write-Ok "RDS available -> $script:DB_HOST"
}

# ---------------------------------------------------------------------------
# STEP 2: EC2 BACKEND API
# ---------------------------------------------------------------------------
function Deploy-Backend {
  Write-Header "STEP 2/5: EC2 BACKEND API"

  # Idempotent: reuse an existing running instance (avoids duplicate EC2 on re-run)
  $existingEc2 = Invoke-AwsJson @("ec2","describe-instances","--filters","Name=tag:Name,Values=$EC2_TAG_NAME","Name=instance-state-name,Values=pending,running","--region",$AWS_REGION)
  if ($existingEc2 -and $existingEc2.Reservations.Count -gt 0) {
    $inst = $existingEc2.Reservations[0].Instances[0]
    $script:EC2_INSTANCE_ID = $inst.InstanceId
    $script:EC2_PUBLIC_DNS  = $inst.PublicDnsName
    $script:EC2_PUBLIC_IP   = $inst.PublicIpAddress
    Write-Ok "Reusing existing EC2 $($script:EC2_INSTANCE_ID) -> $script:EC2_PUBLIC_DNS ($script:EC2_PUBLIC_IP)"
    return
  }

  # --- Bundle server code and upload to a private S3 code bucket ---
  Write-Step "Bundling server code..."
  $zipPath = Join-Path $env:TEMP "arecanut-server.zip"
  if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
  # Zip the CONTENTS of server/ (exclude node_modules; EC2 runs npm install)
  $items = Get-ChildItem -Path "server" -Exclude "node_modules"
  Compress-Archive -Path $items.FullName -DestinationPath $zipPath -Force
  Write-Ok "Created $zipPath"

  Write-Step "Uploading code bundle to S3 ($script:CODE_BUCKET)..."
  $exists = & aws s3 ls "s3://$script:CODE_BUCKET" --region $AWS_REGION 2>$null
  if (-not $exists) {
    if ($AWS_REGION -eq "us-east-1") {
      & aws s3api create-bucket --bucket $script:CODE_BUCKET --region $AWS_REGION | Out-Null
    } else {
      & aws s3api create-bucket --bucket $script:CODE_BUCKET --region $AWS_REGION --create-bucket-configuration "LocationConstraint=$AWS_REGION" | Out-Null
    }
  }
  & aws s3 cp $zipPath "s3://$script:CODE_BUCKET/server.zip" --region $AWS_REGION | Out-Null
  $presigned = & aws s3 presign "s3://$script:CODE_BUCKET/server.zip" --expires-in 3600 --region $AWS_REGION
  Write-Ok "Uploaded; generated pre-signed download URL"

  # --- Security group for the API instance (SSH + API port) ---
  Write-Step "Creating API security group '$EC2_SG_NAME'..."
  $sg = Invoke-AwsJson @("ec2","describe-security-groups","--filters","Name=group-name,Values=$EC2_SG_NAME","--region",$AWS_REGION)
  if ($sg -and $sg.SecurityGroups.Count -gt 0) {
    $apiSgId = $sg.SecurityGroups[0].GroupId
    Write-Ok "Reusing security group $apiSgId"
  } else {
    $apiSgId = (& aws ec2 create-security-group --group-name $EC2_SG_NAME --description "Arecanut API" --vpc-id $script:VPC_ID --query "GroupId" --output text --region $AWS_REGION)
    & aws ec2 authorize-security-group-ingress --group-id $apiSgId --protocol tcp --port 22        --cidr 0.0.0.0/0 --region $AWS_REGION | Out-Null
    & aws ec2 authorize-security-group-ingress --group-id $apiSgId --protocol tcp --port $API_PORT --cidr 0.0.0.0/0 --region $AWS_REGION | Out-Null
    Write-Ok "Created security group $apiSgId (ports 22 + $API_PORT open)"
  }
  $script:API_SG_ID = $apiSgId

  # --- Resolve latest Ubuntu 22.04 LTS AMI (Canonical) ---
  Write-Step "Resolving latest Ubuntu 22.04 LTS AMI..."
  $amiId = (& aws ec2 describe-images --owners 099720109477 `
    --filters "Name=name,Values=ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*" "Name=state,Values=available" `
    --query "sort_by(Images,&CreationDate)[-1].ImageId" --output text --region $AWS_REGION)
  if ([string]::IsNullOrWhiteSpace($amiId) -or $amiId -eq "None") { Die "Could not resolve an Ubuntu 22.04 AMI." }
  Write-Ok "AMI $amiId"

  # --- Build user-data (installs Node, downloads code, writes .env, starts API, seeds admin) ---
  $userData = @"
#!/bin/bash
set -xe
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y curl unzip ca-certificates
curl -fsSL https://deb.nodesource.com/setup_20.x | bash -
apt-get install -y nodejs
mkdir -p /opt/app && cd /opt/app
curl -sSL "$presigned" -o /opt/app/server.zip
unzip -o /opt/app/server.zip -d /opt/app
cd /opt/app
npm install --production
cat > /opt/app/.env <<'ENVEOF'
NODE_ENV=production
PORT=$API_PORT
DB_HOST=$($script:DB_HOST)
DB_PORT=$DB_PORT
DB_NAME=$DB_NAME
DB_USER=$DB_USER
DB_PASSWORD=$DB_PASSWORD
JWT_SECRET=$JWT_SECRET
CLOUDINARY_CLOUD_NAME=$CLOUDINARY_CLOUD_NAME
CLOUDINARY_API_KEY=$CLOUDINARY_API_KEY
CLOUDINARY_API_SECRET=$CLOUDINARY_API_SECRET
CORS_ORIGIN=
ENVEOF
node /opt/app/create_admin.js || true
npm install -g pm2
pm2 start /opt/app/index.js --name arecanut-api
pm2 save
"@
  $udPath = Join-Path $env:TEMP "arecanut-userdata.sh"
  # write LF line endings for bash
  [System.IO.File]::WriteAllText($udPath, ($userData -replace "`r`n","`n"))

  Write-Step "Launching EC2 instance..."
  $instanceId = (& aws ec2 run-instances `
    --image-id $amiId `
    --instance-type $EC2_INSTANCE_TYPE `
    --security-group-ids $apiSgId `
    --user-data "file://$udPath" `
    --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=$EC2_TAG_NAME}]" `
    --query "Instances[0].InstanceId" --output text --region $AWS_REGION)
  if ([string]::IsNullOrWhiteSpace($instanceId)) { Die "EC2 launch failed (check IAM permissions for ec2:RunInstances)." }
  $script:EC2_INSTANCE_ID = $instanceId
  Write-Ok "Launched $instanceId"

  Write-Step "Waiting for instance to start..."
  & aws ec2 wait instance-running --instance-ids $instanceId --region $AWS_REGION
  $desc = Invoke-AwsJson @("ec2","describe-instances","--instance-ids",$instanceId,"--region",$AWS_REGION)
  $script:EC2_PUBLIC_DNS = $desc.Reservations[0].Instances[0].PublicDnsName
  $script:EC2_PUBLIC_IP  = $desc.Reservations[0].Instances[0].PublicIpAddress
  Write-Ok "EC2 running -> $script:EC2_PUBLIC_DNS ($script:EC2_PUBLIC_IP)"
  Write-Host "  (the API needs ~2-3 min more to finish npm install & start)" -ForegroundColor DarkGray
}

# ---------------------------------------------------------------------------
# STEP 3: S3 FRONTEND
# ---------------------------------------------------------------------------
function Create-FrontendBucket {
  Write-Header "STEP 3/5: S3 WEBSITE BUCKET"
  Write-Step "Ensuring S3 website bucket ($script:FRONTEND_BUCKET)..."
  $exists = & aws s3 ls "s3://$script:FRONTEND_BUCKET" --region $AWS_REGION 2>$null
  if (-not $exists) {
    if ($AWS_REGION -eq "us-east-1") {
      & aws s3api create-bucket --bucket $script:FRONTEND_BUCKET --region $AWS_REGION | Out-Null
    } else {
      & aws s3api create-bucket --bucket $script:FRONTEND_BUCKET --region $AWS_REGION --create-bucket-configuration "LocationConstraint=$AWS_REGION" | Out-Null
    }
    # Public static website (simple; no OAC) for a demo
    & aws s3api put-public-access-block --bucket $script:FRONTEND_BUCKET --public-access-block-configuration "BlockPublicAcls=false,IgnorePublicAcls=false,BlockPublicPolicy=false,RestrictPublicBuckets=false" --region $AWS_REGION | Out-Null
    $policy = '{"Version":"2012-10-17","Statement":[{"Sid":"PublicRead","Effect":"Allow","Principal":"*","Action":"s3:GetObject","Resource":"arn:aws:s3:::' + $script:FRONTEND_BUCKET + '/*"}]}'
    $polPath = Join-Path $env:TEMP "arecanut-bucket-policy.json"
    [System.IO.File]::WriteAllText($polPath, $policy)
    & aws s3api put-bucket-policy --bucket $script:FRONTEND_BUCKET --policy "file://$polPath" --region $AWS_REGION | Out-Null
    & aws s3 website "s3://$script:FRONTEND_BUCKET" --index-document index.html --error-document index.html --region $AWS_REGION | Out-Null
    Write-Ok "Bucket created & configured as static website"
  } else {
    Write-Ok "Bucket already exists"
  }
  $script:S3_WEBSITE_DOMAIN = "$script:FRONTEND_BUCKET.s3-website.$AWS_REGION.amazonaws.com"
  Write-Ok "S3 website origin -> $script:S3_WEBSITE_DOMAIN"
}

function Publish-Frontend {
  param([string]$ApiUrl)
  Write-Header "STEP 5/5: BUILD & PUBLISH FRONTEND"
  Write-Step "Building React app (VITE_API_URL=$ApiUrl)..."
  Push-Location client
  "VITE_API_URL=$ApiUrl" | Out-File -FilePath ".env.production" -Encoding ascii
  # Remove node_modules + lock so the correct platform binaries install
  # (avoids the npm optional-dependency bug: @rollup/rollup-<platform> missing)
  if (Test-Path node_modules)      { Remove-Item -Recurse -Force node_modules }
  if (Test-Path package-lock.json) { Remove-Item -Force package-lock.json }
  # Use npm.cmd (the npm.ps1 shim mangles args -> "Unknown command: pm")
  & npm.cmd install
  & npm.cmd run build
  if ($LASTEXITCODE -ne 0) { Pop-Location; Die "Frontend build failed." }
  Pop-Location
  Write-Ok "Frontend built"

  Write-Step "Uploading build to S3..."
  & aws s3 sync client/dist "s3://$script:FRONTEND_BUCKET" --delete --region $AWS_REGION | Out-Null
  Write-Ok "Uploaded -> http://$script:S3_WEBSITE_DOMAIN"
}

# ---------------------------------------------------------------------------
# STEP 4: CLOUDFRONT (S3 default + EC2 for /api/*)
# ---------------------------------------------------------------------------
function Deploy-CloudFront {
  Write-Header "STEP 4/5: CLOUDFRONT CDN"

  # Idempotent: reuse an existing distribution with our comment
  $list = Invoke-AwsJson @("cloudfront","list-distributions")
  if ($list -and $list.DistributionList.Items) {
    $found = $list.DistributionList.Items | Where-Object { $_.Comment -eq "Arecanut Auction" } | Select-Object -First 1
    if ($found) {
      $script:CF_DIST_ID = $found.Id
      $script:CF_DOMAIN  = $found.DomainName
      Write-Ok "Reusing CloudFront $($script:CF_DIST_ID) -> https://$script:CF_DOMAIN"
      return
    }
  }

  $caller = "arecanut-" + [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
  $cfg = @"
{
  "CallerReference": "$caller",
  "Comment": "Arecanut Auction",
  "Enabled": true,
  "DefaultRootObject": "index.html",
  "Origins": {
    "Quantity": 2,
    "Items": [
      {
        "Id": "s3-frontend",
        "DomainName": "$script:S3_WEBSITE_DOMAIN",
        "CustomOriginConfig": { "HTTPPort": 80, "HTTPSPort": 443, "OriginProtocolPolicy": "http-only", "OriginSslProtocols": { "Quantity": 1, "Items": ["TLSv1.2"] } }
      },
      {
        "Id": "ec2-api",
        "DomainName": "$script:EC2_PUBLIC_DNS",
        "CustomOriginConfig": { "HTTPPort": $API_PORT, "HTTPSPort": 443, "OriginProtocolPolicy": "http-only", "OriginSslProtocols": { "Quantity": 1, "Items": ["TLSv1.2"] } }
      }
    ]
  },
  "DefaultCacheBehavior": {
    "TargetOriginId": "s3-frontend",
    "ViewerProtocolPolicy": "redirect-to-https",
    "AllowedMethods": { "Quantity": 2, "Items": ["GET","HEAD"], "CachedMethods": { "Quantity": 2, "Items": ["GET","HEAD"] } },
    "Compress": true,
    "ForwardedValues": { "QueryString": false, "Cookies": { "Forward": "none" }, "Headers": { "Quantity": 0 } },
    "MinTTL": 0, "DefaultTTL": 3600, "MaxTTL": 86400
  },
  "CacheBehaviors": {
    "Quantity": 1,
    "Items": [
      {
        "PathPattern": "/api/*",
        "TargetOriginId": "ec2-api",
        "ViewerProtocolPolicy": "https-only",
        "AllowedMethods": { "Quantity": 7, "Items": ["GET","HEAD","OPTIONS","PUT","POST","PATCH","DELETE"], "CachedMethods": { "Quantity": 2, "Items": ["GET","HEAD"] } },
        "Compress": true,
        "ForwardedValues": { "QueryString": true, "Cookies": { "Forward": "all" }, "Headers": { "Quantity": 4, "Items": ["Authorization","Content-Type","Accept","Origin"] } },
        "MinTTL": 0, "DefaultTTL": 0, "MaxTTL": 0
      }
    ]
  },
  "CustomErrorResponses": {
    "Quantity": 2,
    "Items": [
      { "ErrorCode": 403, "ResponsePagePath": "/index.html", "ResponseCode": "200", "ErrorCachingMinTTL": 0 },
      { "ErrorCode": 404, "ResponsePagePath": "/index.html", "ResponseCode": "200", "ErrorCachingMinTTL": 0 }
    ]
  }
}
"@
  $cfgPath = Join-Path $env:TEMP "arecanut-cf.json"
  [System.IO.File]::WriteAllText($cfgPath, $cfg)

  Write-Step "Creating CloudFront distribution..."
  $cfOut = & aws cloudfront create-distribution --distribution-config "file://$cfgPath" 2>&1
  if ($LASTEXITCODE -ne 0) { Write-Host ($cfOut | Out-String) -ForegroundColor Red; Die "CloudFront creation failed." }
  $dist = $cfOut | ConvertFrom-Json
  $script:CF_DIST_ID = $dist.Distribution.Id
  $script:CF_DOMAIN  = $dist.Distribution.DomainName
  Write-Ok "CloudFront created -> https://$script:CF_DOMAIN (id $script:CF_DIST_ID)"
  Write-Host "  (CloudFront takes ~15 min to fully deploy worldwide)" -ForegroundColor DarkGray
}

# ---------------------------------------------------------------------------
# MAIN
# ---------------------------------------------------------------------------
Write-Header "ARECANUT AUCTION - SINGLE-SCRIPT AWS DEPLOYMENT"

Check-Prerequisites

# Default VPC
$script:VPC_ID = (& aws ec2 describe-vpcs --filters "Name=isDefault,Values=true" --query "Vpcs[0].VpcId" --output text --region $AWS_REGION)
if ([string]::IsNullOrWhiteSpace($script:VPC_ID) -or $script:VPC_ID -eq "None") { Die "No default VPC found in $AWS_REGION." }
Write-Ok "Default VPC $script:VPC_ID"

# Generate secrets if not provided
if ([string]::IsNullOrEmpty($DB_PASSWORD)) { $DB_PASSWORD = New-RandomAlnum 20 }
if ([string]::IsNullOrEmpty($JWT_SECRET))  { $JWT_SECRET  = New-RandomAlnum 32 }

Write-Host "`nPlan:" -ForegroundColor Cyan
Write-Host "  Region        : $AWS_REGION"
Write-Host "  RDS           : $RDS_DB_IDENTIFIER ($RDS_INSTANCE_CLASS, MySQL)"
Write-Host "  EC2 API       : $EC2_INSTANCE_TYPE (Ubuntu 22.04 LTS)"
Write-Host "  S3 frontend   : arecanut-frontend-<account>"
Write-Host "  CloudFront    : S3 default + EC2 for /api/*"
Write-Host "  Est. time     : ~25-30 min (RDS + CloudFront waits)`n"
if ($env:ARECANUT_AUTO_CONFIRM -eq "yes") {
  Write-Host "Auto-confirm enabled (ARECANUT_AUTO_CONFIRM=yes)" -ForegroundColor DarkGray
} else {
  $confirm = Read-Host "This creates BILLABLE AWS resources. Proceed? (yes/no)"
  if ($confirm -ne "yes") { Die "Deployment cancelled." }
}

Provision-Database
Deploy-Backend
Create-FrontendBucket
Deploy-CloudFront
# Build the frontend pointing at the CloudFront URL (same-origin /api routing)
Publish-Frontend -ApiUrl ("https://$script:CF_DOMAIN")

Write-Header "DEPLOYMENT COMPLETE"
Write-Host "Frontend (CloudFront) : https://$script:CF_DOMAIN"       -ForegroundColor Green
Write-Host "Frontend (S3 direct)  : http://$script:S3_WEBSITE_DOMAIN" -ForegroundColor Green
Write-Host "API health check      : http://$script:EC2_PUBLIC_IP`:$API_PORT/" -ForegroundColor Green
Write-Host "Admin login           : admin@arecanut.com / adminpassword123" -ForegroundColor Green
Write-Host ""
Write-Host "Notes:" -ForegroundColor Yellow
Write-Host "  - CloudFront needs ~15 min to finish deploying before https URL is live."
Write-Host "  - EC2 needs ~2-3 min after launch to finish installing & starting the API."
Write-Host "  - DB password & JWT were auto-generated and baked into the EC2 .env."
Write-Host "  - Tear everything down with: .\cleanup.ps1"
