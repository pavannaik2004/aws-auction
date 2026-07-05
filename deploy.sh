#!/bin/bash

# Arecanut Auction - Automated AWS Deployment Script
# This script automates the entire deployment process to AWS
# Prerequisites: AWS CLI installed and configured, EB CLI installed

set -e  # Exit on error

# Colors for output
GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Configuration - EDIT THESE BEFORE RUNNING
AWS_REGION="ap-south-1"
EB_APP_NAME="arecanut-auction"
EB_ENV_NAME="arecanut-api-prod"
S3_BUCKET_NAME="arecanut-frontend-prod"
CLOUDFRONT_DIST_ID=""  # Leave empty if not using CloudFront yet; fill in after first deployment

# Database Configuration
DB_HOST=""
DB_PORT="3306"
DB_NAME="arecanut_auction"
DB_USER=""
DB_PASSWORD=""

# JWT Secret (generate a strong one)
JWT_SECRET=""

# Cloudinary Configuration (Get these from https://cloudinary.com/console)
CLOUDINARY_CLOUD_NAME="drv6dcmld"
CLOUDINARY_API_KEY="897511882144846"
CLOUDINARY_API_SECRET="oGHbt3uNzjanrvagDfsj_whH5rc"

# Frontend API URL (your EB environment URL, e.g., arecanut-api-prod.us-east-1.elasticbeanstalk.com)
FRONTEND_API_URL=""

# CORS Origin (same as frontend CloudFront or S3 domain)
CORS_ORIGIN=""

# ============================================================================
# HELPER FUNCTIONS
# ============================================================================

print_header() {
  echo -e "\n${GREEN}========================================${NC}"
  echo -e "${GREEN}$1${NC}"
  echo -e "${GREEN}========================================${NC}\n"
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

check_prerequisites() {
  print_step "Checking prerequisites..."

  command -v aws &> /dev/null || print_error "AWS CLI not found. Install it with: pip install awscli"
  print_success "AWS CLI is installed"

  command -v git &> /dev/null || print_error "Git not found. Install it first."
  print_success "Git is installed"

  # Check if we have AWS credentials configured
  aws sts get-caller-identity &> /dev/null || print_error "AWS credentials not configured. Run: aws configure"
  print_success "AWS credentials are configured"

  # Check if configuration variables are set
  if [ -z "$DB_HOST" ] || [ -z "$DB_USER" ] || [ -z "$JWT_SECRET" ]; then
    print_error "Please fill in the configuration variables at the top of this script (DB_HOST, DB_USER, JWT_SECRET, etc.)"
  fi
  print_success "Configuration variables are set"
}

deploy_backend() {
  print_header "STEP 1: DEPLOYING BACKEND TO ELASTIC BEANSTALK"

  cd server

  print_step "Installing backend dependencies..."
  npm install --production
  print_success "Backend dependencies installed"

  print_step "Checking if EB application exists..."
  if ! eb appversion --all 2>/dev/null | grep -q "$EB_APP_NAME"; then
    print_step "Creating EB application..."
    eb init -p "Node.js 18 running on 64bit Ubuntu" "$EB_APP_NAME" --region "$AWS_REGION"
    print_success "EB application created"
  else
    print_success "EB application already exists"
  fi

  print_step "Creating/updating EB environment..."
  if eb status 2>/dev/null | grep -q "$EB_ENV_NAME"; then
    print_success "EB environment $EB_ENV_NAME already exists"
  else
    print_step "Creating EB environment (this may take 5-10 minutes)..."
    eb create "$EB_ENV_NAME" \
      --instance-type t3.micro \
      --scale 1 \
      --envvars "DB_HOST=$DB_HOST,DB_PORT=$DB_PORT,DB_NAME=$DB_NAME,DB_USER=$DB_USER,DB_PASSWORD=$DB_PASSWORD,JWT_SECRET=$JWT_SECRET,CLOUDINARY_CLOUD_NAME=$CLOUDINARY_CLOUD_NAME,CLOUDINARY_API_KEY=$CLOUDINARY_API_KEY,CLOUDINARY_API_SECRET=$CLOUDINARY_API_SECRET,CORS_ORIGIN=$CORS_ORIGIN,NODE_ENV=production"
    print_success "EB environment created"
  fi

  print_step "Updating EB environment variables..."
  eb setenv \
    DB_HOST="$DB_HOST" \
    DB_PORT="$DB_PORT" \
    DB_NAME="$DB_NAME" \
    DB_USER="$DB_USER" \
    DB_PASSWORD="$DB_PASSWORD" \
    JWT_SECRET="$JWT_SECRET" \
    CLOUDINARY_CLOUD_NAME="$CLOUDINARY_CLOUD_NAME" \
    CLOUDINARY_API_KEY="$CLOUDINARY_API_KEY" \
    CLOUDINARY_API_SECRET="$CLOUDINARY_API_SECRET" \
    CORS_ORIGIN="$CORS_ORIGIN" \
    NODE_ENV="production"
  print_success "Environment variables updated"

  print_step "Deploying to EB..."
  eb deploy
  print_success "Backend deployed to EB"

  # Get EB environment URL
  EB_URL=$(eb status | grep "Environment URL" | awk '{print $NF}')
  print_success "EB Environment URL: $EB_URL"

  cd ..
}

seed_admin() {
  print_header "STEP 2: SEEDING ADMIN USER"

  print_step "Creating admin user via SSH..."
  cd server

  # SSH into EB and run create_admin.js
  eb ssh -c "cd /var/app/current && node create_admin.js"

  print_success "Admin user created (email: admin@arecanut.com, password: adminpassword123)"
  print_step "Remember to change the admin password after first login!"

  cd ..
}

deploy_frontend() {
  print_header "STEP 3: BUILDING AND DEPLOYING FRONTEND"

  cd client

  print_step "Installing frontend dependencies..."
  npm install
  print_success "Frontend dependencies installed"

  print_step "Building frontend..."
  npm run build
  print_success "Frontend built successfully"

  print_step "Uploading to S3 bucket: $S3_BUCKET_NAME..."

  # Create bucket if it doesn't exist
  if ! aws s3 ls "s3://$S3_BUCKET_NAME" 2>/dev/null; then
    print_step "Creating S3 bucket..."
    aws s3 mb "s3://$S3_BUCKET_NAME" --region "$AWS_REGION"
    print_success "S3 bucket created"

    # Block public access
    aws s3api put-public-access-block \
      --bucket "$S3_BUCKET_NAME" \
      --public-access-block-configuration \
      "BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true"
    print_success "S3 bucket public access blocked (use CloudFront)"
  fi

  # Sync frontend build to S3
  aws s3 sync dist "s3://$S3_BUCKET_NAME" --delete --region "$AWS_REGION"
  print_success "Frontend uploaded to S3"

  # Invalidate CloudFront if distribution ID is provided
  if [ -n "$CLOUDFRONT_DIST_ID" ]; then
    print_step "Invalidating CloudFront cache..."
    aws cloudfront create-invalidation --distribution-id "$CLOUDFRONT_DIST_ID" --paths "/*" --region "$AWS_REGION"
    print_success "CloudFront cache invalidated"
  else
    print_step "CloudFront distribution ID not set. Skipping cache invalidation."
    print_step "After you create a CloudFront distribution, update CLOUDFRONT_DIST_ID in this script."
  fi

  cd ..
}

print_validation_steps() {
  print_header "DEPLOYMENT COMPLETE! VALIDATION STEPS"

  echo -e "${YELLOW}Please verify the following:${NC}\n"

  echo "1. ${GREEN}Backend${NC}"
  echo "   - Open $EB_URL in your browser"
  echo "   - You should see: 'Arecanut Auction API is running...'"
  echo ""

  echo "2. ${GREEN}Database${NC}"
  echo "   - Admin user created: admin@arecanut.com / adminpassword123"
  echo "   - Change password after first login"
  echo ""

  echo "3. ${GREEN}Frontend${NC}"
  if [ -n "$CLOUDFRONT_DIST_ID" ]; then
    echo "   - Your CloudFront distribution is already configured"
    echo "   - Frontend files uploaded to S3"
  else
    echo "   - Frontend files uploaded to S3: s3://$S3_BUCKET_NAME"
    echo "   - TODO: Create a CloudFront distribution pointing to this bucket"
    echo "   - Configure OAC (Origin Access Control) for S3"
    echo "   - Add custom error responses (404/403 → /index.html)"
  fi
  echo ""

  echo "4. ${GREEN}CORS${NC}"
  echo "   - CORS_ORIGIN set to: $CORS_ORIGIN"
  echo "   - Check browser console for CORS errors"
  echo ""

  echo -e "${YELLOW}Next steps:${NC}"
  echo "   - Log in with: admin@arecanut.com / adminpassword123"
  echo "   - Test the auction flow (create, bid, close auctions)"
  echo "   - Monitor logs: ${GREEN}eb logs${NC}"
  echo "   - SSH into instance: ${GREEN}eb ssh${NC}"
  echo ""
}

# ============================================================================
# MAIN EXECUTION
# ============================================================================

print_header "ARECANUT AUCTION - AUTOMATED AWS DEPLOYMENT"

# Interactive setup if variables are empty
if [ -z "$DB_HOST" ]; then
  echo "Some configuration variables are empty. Please provide them:"

  read -p "Enter RDS Database Host (e.g., mydb.abc123.us-east-1.rds.amazonaws.com): " DB_HOST
  read -p "Enter Database User: " DB_USER
  read -s -p "Enter Database Password: " DB_PASSWORD
  echo ""
  read -p "Enter JWT Secret (or press Enter to generate one): " JWT_SECRET
  [ -z "$JWT_SECRET" ] && JWT_SECRET=$(openssl rand -base64 32)

  read -p "Enter EB Environment URL (e.g., arecanut-api-prod.us-east-1.elasticbeanstalk.com): " FRONTEND_API_URL
  read -p "Enter CORS Origin (same as your frontend domain, or leave empty for now): " CORS_ORIGIN
  [ -z "$CORS_ORIGIN" ] && CORS_ORIGIN="*"

  read -p "Enter Cloudinary Cloud Name (or press Enter to skip): " CLOUDINARY_CLOUD_NAME
  read -p "Enter Cloudinary API Key (or press Enter to skip): " CLOUDINARY_API_KEY
  read -s -p "Enter Cloudinary API Secret (or press Enter to skip): " CLOUDINARY_API_SECRET
  echo ""
fi

check_prerequisites

print_step "Starting deployment process..."
echo "Configuration:"
echo "  AWS Region: $AWS_REGION"
echo "  EB App: $EB_APP_NAME"
echo "  EB Environment: $EB_ENV_NAME"
echo "  S3 Bucket: $S3_BUCKET_NAME"
echo "  Database: $DB_NAME"
echo ""

read -p "Proceed with deployment? (yes/no): " confirm
if [ "$confirm" != "yes" ]; then
  print_error "Deployment cancelled"
fi

deploy_backend
seed_admin
deploy_frontend
print_validation_steps

print_header "DEPLOYMENT FINISHED!"
print_success "Your application is now deployed to AWS!"
