# Arecanut Auction - Automated AWS Deployment Script (PowerShell)
# This script automates the entire deployment process to AWS
# Prerequisites: AWS CLI installed and configured

# ============================================================================
# CONFIGURATION - EDIT THESE BEFORE RUNNING
# ============================================================================

$AWS_REGION = "ap-south-1"
$EB_APP_NAME = "arecanut-auction"
$EB_ENV_NAME = "arecanut-api-prod"
$S3_BUCKET_NAME = "arecanut-frontend-prod"
$CLOUDFRONT_DIST_ID = ""  # Leave empty if not using CloudFront yet

# Database Configuration
$DB_HOST = ""  # e.g., mydb.abc123.ap-south-1.rds.amazonaws.com
$DB_PORT = "3306"
$DB_NAME = "arecanut_auction"
$DB_USER = ""
$DB_PASSWORD = ""

# JWT Secret (generate a strong one)
$JWT_SECRET = ""

# Cloudinary Configuration (Get these from https://cloudinary.com/console)
$CLOUDINARY_CLOUD_NAME = "drv6dcmld"
$CLOUDINARY_API_KEY = "897511882144846"
$CLOUDINARY_API_SECRET = "oGHbt3uNzjanrvagDfsj_whH5rc"

# Frontend API URL (your EB environment URL)
$FRONTEND_API_URL = ""

# CORS Origin (CloudFront or S3 domain)
$CORS_ORIGIN = ""

# ============================================================================
# HELPER FUNCTIONS
# ============================================================================

function Write-Header {
  param([string]$Message)
  Write-Host "`n========================================" -ForegroundColor Green
  Write-Host $Message -ForegroundColor Green
  Write-Host "========================================`n" -ForegroundColor Green
}

function Write-Step {
  param([string]$Message)
  Write-Host "`n▶ $Message" -ForegroundColor Yellow
}

function Write-Success {
  param([string]$Message)
  Write-Host "✓ $Message" -ForegroundColor Green
}

function Write-Error {
  param([string]$Message)
  Write-Host "`n✗ Error: $Message" -ForegroundColor Red
  exit 1
}

function Check-Prerequisites {
  Write-Step "Checking prerequisites..."

  # Check AWS CLI
  $awsCli = Get-Command aws -ErrorAction SilentlyContinue
  if (-not $awsCli) {
    Write-Error "AWS CLI not found. Install it with: pip install awscli"
  }
  Write-Success "AWS CLI is installed"

  # Check AWS credentials
  try {
    $null = aws sts get-caller-identity --region $AWS_REGION
  } catch {
    Write-Error "AWS credentials not configured. Run: aws configure"
  }
  Write-Success "AWS credentials are configured"

  # Check configuration
  if ([string]::IsNullOrEmpty($DB_HOST) -or [string]::IsNullOrEmpty($DB_USER) -or [string]::IsNullOrEmpty($JWT_SECRET)) {
    Write-Error "Please fill in the configuration variables at the top of this script"
  }
  Write-Success "Configuration variables are set"
}

function Deploy-Backend {
  Write-Header "STEP 1: DEPLOYING BACKEND TO ELASTIC BEANSTALK"

  Set-Location server

  Write-Step "Installing backend dependencies..."
  npm install --production
  Write-Success "Backend dependencies installed"

  Write-Step "Initializing EB application..."
  eb init -p "Node.js 18 running on 64bit Ubuntu" $EB_APP_NAME --region $AWS_REGION -f

  Write-Step "Creating EB environment (this may take 5-10 minutes)..."
  eb create $EB_ENV_NAME `
    --instance-type t3.micro `
    --scale 1 `
    --envvars "DB_HOST=$DB_HOST,DB_PORT=$DB_PORT,DB_NAME=$DB_NAME,DB_USER=$DB_USER,DB_PASSWORD=$DB_PASSWORD,JWT_SECRET=$JWT_SECRET,CLOUDINARY_CLOUD_NAME=$CLOUDINARY_CLOUD_NAME,CLOUDINARY_API_KEY=$CLOUDINARY_API_KEY,CLOUDINARY_API_SECRET=$CLOUDINARY_API_SECRET,CORS_ORIGIN=$CORS_ORIGIN,NODE_ENV=production"

  Write-Success "Backend deployed to EB"

  Set-Location ..
}

function Seed-Admin {
  Write-Header "STEP 2: SEEDING ADMIN USER"

  Write-Step "Creating admin user..."
  Set-Location server

  # SSH into EB and run create_admin.js
  eb ssh -c "cd /var/app/current && node create_admin.js"

  Write-Success "Admin user created (email: admin@arecanut.com, password: adminpassword123)"
  Write-Step "Remember to change the admin password after first login!"

  Set-Location ..
}

function Deploy-Frontend {
  Write-Header "STEP 3: BUILDING AND DEPLOYING FRONTEND"

  Set-Location client

  Write-Step "Installing frontend dependencies..."
  npm install
  Write-Success "Frontend dependencies installed"

  Write-Step "Building frontend..."
  npm run build
  Write-Success "Frontend built successfully"

  Write-Step "Uploading to S3 bucket: $S3_BUCKET_NAME..."

  # Create bucket if it doesn't exist
  $bucketExists = aws s3 ls "s3://$S3_BUCKET_NAME" --region $AWS_REGION 2>$null
  if (-not $bucketExists) {
    Write-Step "Creating S3 bucket..."
    aws s3 mb "s3://$S3_BUCKET_NAME" --region $AWS_REGION
    Write-Success "S3 bucket created"

    # Block public access
    aws s3api put-public-access-block `
      --bucket $S3_BUCKET_NAME `
      --public-access-block-configuration "BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true" `
      --region $AWS_REGION
    Write-Success "S3 bucket public access blocked"
  }

  # Sync frontend build to S3
  aws s3 sync dist "s3://$S3_BUCKET_NAME" --delete --region $AWS_REGION
  Write-Success "Frontend uploaded to S3"

  # Invalidate CloudFront if distribution ID is provided
  if (-not [string]::IsNullOrEmpty($CLOUDFRONT_DIST_ID)) {
    Write-Step "Invalidating CloudFront cache..."
    aws cloudfront create-invalidation --distribution-id $CLOUDFRONT_DIST_ID --paths "/*" --region $AWS_REGION
    Write-Success "CloudFront cache invalidated"
  } else {
    Write-Step "CloudFront distribution ID not set. Skipping cache invalidation."
  }

  Set-Location ..
}

function Print-ValidationSteps {
  Write-Header "DEPLOYMENT COMPLETE! VALIDATION STEPS"

  Write-Host "Please verify the following:" -ForegroundColor Yellow
  Write-Host ""

  Write-Host "1. Backend" -ForegroundColor Green
  Write-Host "   - Open your EB environment URL in browser"
  Write-Host "   - You should see: 'Arecanut Auction API is running...'"
  Write-Host ""

  Write-Host "2. Database" -ForegroundColor Green
  Write-Host "   - Admin user created: admin@arecanut.com / adminpassword123"
  Write-Host "   - Change password after first login"
  Write-Host ""

  Write-Host "3. Frontend" -ForegroundColor Green
  if (-not [string]::IsNullOrEmpty($CLOUDFRONT_DIST_ID)) {
    Write-Host "   - Frontend files uploaded to S3: s3://$S3_BUCKET_NAME"
    Write-Host "   - CloudFront distribution configured"
  } else {
    Write-Host "   - Frontend files uploaded to S3: s3://$S3_BUCKET_NAME"
    Write-Host "   - TODO: Create a CloudFront distribution"
  }
  Write-Host ""

  Write-Host "Next steps:" -ForegroundColor Yellow
  Write-Host "   - Log in with: admin@arecanut.com / adminpassword123"
  Write-Host "   - Test the auction flow"
  Write-Host "   - View logs: eb logs"
  Write-Host "   - SSH into instance: eb ssh"
}

# ============================================================================
# MAIN EXECUTION
# ============================================================================

Write-Header "ARECANUT AUCTION - AUTOMATED AWS DEPLOYMENT"

# Interactive setup if variables are empty
if ([string]::IsNullOrEmpty($DB_HOST)) {
  Write-Host "Some configuration variables are empty. Please provide them:" -ForegroundColor Yellow
  Write-Host ""

  $DB_HOST = Read-Host "Enter RDS Database Host (e.g., mydb.abc123.us-east-1.rds.amazonaws.com)"
  $DB_USER = Read-Host "Enter Database User"
  $DB_PASSWORD = Read-Host "Enter Database Password" -AsSecureString
  $DB_PASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToCoTaskMemUnicode($DB_PASSWORD))

  $JWT_SECRET = Read-Host "Enter JWT Secret (or press Enter to generate one)"
  if ([string]::IsNullOrEmpty($JWT_SECRET)) {
    $jwtBytes = New-Object byte[] 24
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($jwtBytes)
    $JWT_SECRET = [System.Convert]::ToBase64String($jwtBytes)
  }

  $CLOUDINARY_CLOUD_NAME = Read-Host "Enter Cloudinary Cloud Name (optional)"
  $CLOUDINARY_API_KEY = Read-Host "Enter Cloudinary API Key (optional)"
  $CLOUDINARY_API_SECRET = Read-Host "Enter Cloudinary API Secret (optional)"

  $CORS_ORIGIN = Read-Host "Enter CORS Origin (or leave empty for now)"
  if ([string]::IsNullOrEmpty($CORS_ORIGIN)) {
    $CORS_ORIGIN = "*"
  }
}

Check-Prerequisites

Write-Host "Configuration:" -ForegroundColor Cyan
Write-Host "  AWS Region: $AWS_REGION"
Write-Host "  EB App: $EB_APP_NAME"
Write-Host "  EB Environment: $EB_ENV_NAME"
Write-Host "  S3 Bucket: $S3_BUCKET_NAME"
Write-Host "  Database: $DB_NAME"
Write-Host ""

$confirm = Read-Host "Proceed with deployment? (yes/no)"
if ($confirm -ne "yes") {
  Write-Error "Deployment cancelled"
}

Deploy-Backend
Seed-Admin
Deploy-Frontend
Print-ValidationSteps

Write-Header "DEPLOYMENT FINISHED!"
Write-Success "Your application is now deployed to AWS!"
