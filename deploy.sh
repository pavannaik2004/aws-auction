#!/bin/bash
# Arecanut Auction - Single-Script AWS Deployment (bash, aws-CLI only)
# ============================================================================
# Creates EVERYTHING in one run using ONLY the aws CLI (no eb CLI):
#   1. RDS MySQL database        (+ security group)
#   2. EC2 instance running the Node API   (code delivered via S3 pre-signed URL)
#   3. S3 bucket (React frontend, static website)
#   4. CloudFront distribution   (HTTPS CDN;  /api/* -> EC2,  everything else -> S3)
#
# Prerequisites: aws CLI configured (aws configure), Node.js + npm, zip.
# Tear everything down afterwards with: ./cleanup.sh
# ============================================================================

set -uo pipefail

# ---------------------------------------------------------------------------
# CONFIGURATION
# ---------------------------------------------------------------------------
AWS_REGION="ap-south-1"

# RDS
RDS_DB_IDENTIFIER="arecanut-mysql-prod"   # MUST match cleanup.sh
RDS_SG_NAME="arecanut-rds-sg"
RDS_INSTANCE_CLASS="db.t3.micro"
RDS_STORAGE_GB=20
DB_NAME="arecanut_auction"
DB_USER="arecanutadmin"
DB_PASSWORD="adminadmin"                  # memorable password for the demo (RDS min 8 chars)
DB_PORT="3306"

# EC2 (backend API)
EC2_SG_NAME="arecanut-api-sg"
EC2_INSTANCE_TYPE="t3.micro"
EC2_TAG_NAME="arecanut-api"
API_PORT=5000

# Secrets / third-party
JWT_SECRET=""                             # auto-generated if empty
CLOUDINARY_CLOUD_NAME="drv6dcmld"
CLOUDINARY_API_KEY="897511882144846"
CLOUDINARY_API_SECRET="oGHbt3uNzjanrvagDfsj_whH5rc"   # NOTE: rotate these; committed to git

# ---------------------------------------------------------------------------
# HELPERS
# ---------------------------------------------------------------------------
GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; GRAY='\033[0;90m'; NC='\033[0m'
header() { echo -e "\n${GREEN}========================================${NC}"; echo -e "${GREEN}$1${NC}"; echo -e "${GREEN}========================================${NC}\n"; }
step()   { echo -e "\n${YELLOW}> $1${NC}"; }
ok()     { echo -e "  ${GREEN}[ok]${NC} $1"; }
die()    { echo -e "\n${RED}[ERROR] $1${NC}"; exit 1; }

rand_alnum() { LC_ALL=C tr -dc 'a-zA-Z0-9' < /dev/urandom | head -c "${1:-32}"; }

# ---------------------------------------------------------------------------
# PREREQUISITES
# ---------------------------------------------------------------------------
check_prerequisites() {
  step "Checking prerequisites..."
  command -v aws  >/dev/null 2>&1 || die "AWS CLI not found. Install it and run 'aws configure'."
  command -v node >/dev/null 2>&1 || die "Node.js not found. Install Node 18+."
  command -v zip  >/dev/null 2>&1 || die "'zip' not found. Install it (e.g. sudo apt-get install -y zip)."
  ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text --region "$AWS_REGION" 2>/dev/null) \
    || die "AWS credentials not configured. Run 'aws configure'."
  ok "AWS account $ACCOUNT_ID, region $AWS_REGION"
  # Bucket names must be globally unique -> suffix with account id
  FRONTEND_BUCKET="arecanut-frontend-$ACCOUNT_ID"
  CODE_BUCKET="arecanut-deploy-$ACCOUNT_ID"
}

# ---------------------------------------------------------------------------
# STEP 1: RDS MYSQL
# ---------------------------------------------------------------------------
provision_database() {
  header "STEP 1/5: RDS MYSQL DATABASE"

  local status
  status=$(aws rds describe-db-instances --db-instance-identifier "$RDS_DB_IDENTIFIER" \
    --query 'DBInstances[0].DBInstanceStatus' --output text --region "$AWS_REGION" 2>/dev/null || true)
  if [ -n "$status" ] && [ "$status" != "None" ]; then
    DB_HOST=$(aws rds describe-db-instances --db-instance-identifier "$RDS_DB_IDENTIFIER" \
      --query 'DBInstances[0].Endpoint.Address' --output text --region "$AWS_REGION")
    ok "RDS already exists -> $DB_HOST"
    return
  fi

  step "Creating RDS security group '$RDS_SG_NAME'..."
  local rds_sg
  rds_sg=$(aws ec2 describe-security-groups --filters "Name=group-name,Values=$RDS_SG_NAME" \
    --query 'SecurityGroups[0].GroupId' --output text --region "$AWS_REGION" 2>/dev/null || true)
  if [ -z "$rds_sg" ] || [ "$rds_sg" = "None" ]; then
    rds_sg=$(aws ec2 create-security-group --group-name "$RDS_SG_NAME" \
      --description "Arecanut RDS MySQL" --vpc-id "$VPC_ID" \
      --query GroupId --output text --region "$AWS_REGION")
    # Demo simplicity: allow MySQL from anywhere. Lock this down for production.
    aws ec2 authorize-security-group-ingress --group-id "$rds_sg" --protocol tcp --port 3306 \
      --cidr 0.0.0.0/0 --region "$AWS_REGION" >/dev/null
    ok "Created security group $rds_sg (port 3306 open)"
  else
    ok "Reusing security group $rds_sg"
  fi

  step "Creating RDS MySQL instance (this takes ~10 minutes)..."
  aws rds create-db-instance \
    --db-instance-identifier "$RDS_DB_IDENTIFIER" \
    --db-instance-class "$RDS_INSTANCE_CLASS" \
    --engine mysql \
    --master-username "$DB_USER" \
    --master-user-password "$DB_PASSWORD" \
    --allocated-storage "$RDS_STORAGE_GB" \
    --db-name "$DB_NAME" \
    --vpc-security-group-ids "$rds_sg" \
    --publicly-accessible \
    --backup-retention-period 0 \
    --no-multi-az \
    --region "$AWS_REGION" >/dev/null || die "RDS creation failed (check rds:CreateDBInstance permission)."

  step "Waiting for RDS to become available..."
  aws rds wait db-instance-available --db-instance-identifier "$RDS_DB_IDENTIFIER" --region "$AWS_REGION"
  DB_HOST=$(aws rds describe-db-instances --db-instance-identifier "$RDS_DB_IDENTIFIER" \
    --query 'DBInstances[0].Endpoint.Address' --output text --region "$AWS_REGION")
  ok "RDS available -> $DB_HOST"
}

# ---------------------------------------------------------------------------
# STEP 2: EC2 BACKEND API
# ---------------------------------------------------------------------------
deploy_backend() {
  header "STEP 2/5: EC2 BACKEND API"

  # Idempotent: reuse an existing running instance (avoids duplicate EC2 on re-run)
  local existing
  existing=$(aws ec2 describe-instances \
    --filters "Name=tag:Name,Values=$EC2_TAG_NAME" "Name=instance-state-name,Values=pending,running" \
    --query 'Reservations[0].Instances[0].InstanceId' --output text --region "$AWS_REGION" 2>/dev/null || true)
  if [ -n "$existing" ] && [ "$existing" != "None" ]; then
    EC2_INSTANCE_ID="$existing"
    EC2_PUBLIC_DNS=$(aws ec2 describe-instances --instance-ids "$existing" \
      --query 'Reservations[0].Instances[0].PublicDnsName' --output text --region "$AWS_REGION")
    EC2_PUBLIC_IP=$(aws ec2 describe-instances --instance-ids "$existing" \
      --query 'Reservations[0].Instances[0].PublicIpAddress' --output text --region "$AWS_REGION")
    ok "Reusing existing EC2 $EC2_INSTANCE_ID -> $EC2_PUBLIC_DNS ($EC2_PUBLIC_IP)"
    return
  fi

  # --- Bundle server code and upload to a private S3 code bucket ---
  step "Bundling server code..."
  local zip_path="/tmp/arecanut-server.zip"
  rm -f "$zip_path"
  ( cd server && zip -qr "$zip_path" . -x 'node_modules/*' )
  ok "Created $zip_path"

  step "Uploading code bundle to S3 ($CODE_BUCKET)..."
  if ! aws s3 ls "s3://$CODE_BUCKET" --region "$AWS_REGION" >/dev/null 2>&1; then
    if [ "$AWS_REGION" = "us-east-1" ]; then
      aws s3api create-bucket --bucket "$CODE_BUCKET" --region "$AWS_REGION" >/dev/null
    else
      aws s3api create-bucket --bucket "$CODE_BUCKET" --region "$AWS_REGION" \
        --create-bucket-configuration "LocationConstraint=$AWS_REGION" >/dev/null
    fi
  fi
  aws s3 cp "$zip_path" "s3://$CODE_BUCKET/server.zip" --region "$AWS_REGION" >/dev/null
  local presigned
  presigned=$(aws s3 presign "s3://$CODE_BUCKET/server.zip" --expires-in 3600 --region "$AWS_REGION")
  ok "Uploaded; generated pre-signed download URL"

  # --- Security group for the API instance (SSH + API port) ---
  step "Creating API security group '$EC2_SG_NAME'..."
  local api_sg
  api_sg=$(aws ec2 describe-security-groups --filters "Name=group-name,Values=$EC2_SG_NAME" \
    --query 'SecurityGroups[0].GroupId' --output text --region "$AWS_REGION" 2>/dev/null || true)
  if [ -z "$api_sg" ] || [ "$api_sg" = "None" ]; then
    api_sg=$(aws ec2 create-security-group --group-name "$EC2_SG_NAME" \
      --description "Arecanut API" --vpc-id "$VPC_ID" \
      --query GroupId --output text --region "$AWS_REGION")
    aws ec2 authorize-security-group-ingress --group-id "$api_sg" --protocol tcp --port 22 \
      --cidr 0.0.0.0/0 --region "$AWS_REGION" >/dev/null
    aws ec2 authorize-security-group-ingress --group-id "$api_sg" --protocol tcp --port "$API_PORT" \
      --cidr 0.0.0.0/0 --region "$AWS_REGION" >/dev/null
    ok "Created security group $api_sg (ports 22 + $API_PORT open)"
  else
    ok "Reusing security group $api_sg"
  fi

  # --- Resolve latest Ubuntu 22.04 LTS AMI (Canonical) ---
  step "Resolving latest Ubuntu 22.04 LTS AMI..."
  local ami
  ami=$(aws ec2 describe-images --owners 099720109477 \
    --filters "Name=name,Values=ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*" "Name=state,Values=available" \
    --query 'sort_by(Images,&CreationDate)[-1].ImageId' --output text --region "$AWS_REGION")
  [ -n "$ami" ] && [ "$ami" != "None" ] || die "Could not resolve an Ubuntu 22.04 AMI."
  ok "AMI $ami"

  # --- Build user-data (installs Node, downloads code, writes .env, starts API, seeds admin) ---
  local ud_path="/tmp/arecanut-userdata.sh"
  cat > "$ud_path" <<UDEOF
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
DB_HOST=$DB_HOST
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
UDEOF

  step "Launching EC2 instance..."
  EC2_INSTANCE_ID=$(aws ec2 run-instances \
    --image-id "$ami" \
    --instance-type "$EC2_INSTANCE_TYPE" \
    --security-group-ids "$api_sg" \
    --user-data "file://$ud_path" \
    --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=$EC2_TAG_NAME}]" \
    --query 'Instances[0].InstanceId' --output text --region "$AWS_REGION")
  [ -n "$EC2_INSTANCE_ID" ] && [ "$EC2_INSTANCE_ID" != "None" ] || die "EC2 launch failed (check ec2:RunInstances permission)."
  ok "Launched $EC2_INSTANCE_ID"

  step "Waiting for instance to start..."
  aws ec2 wait instance-running --instance-ids "$EC2_INSTANCE_ID" --region "$AWS_REGION"
  EC2_PUBLIC_DNS=$(aws ec2 describe-instances --instance-ids "$EC2_INSTANCE_ID" \
    --query 'Reservations[0].Instances[0].PublicDnsName' --output text --region "$AWS_REGION")
  EC2_PUBLIC_IP=$(aws ec2 describe-instances --instance-ids "$EC2_INSTANCE_ID" \
    --query 'Reservations[0].Instances[0].PublicIpAddress' --output text --region "$AWS_REGION")
  ok "EC2 running -> $EC2_PUBLIC_DNS ($EC2_PUBLIC_IP)"
  echo -e "  ${GRAY}(the API needs ~2-3 min more to finish npm install & start)${NC}"
}

# ---------------------------------------------------------------------------
# STEP 3: S3 FRONTEND BUCKET
# ---------------------------------------------------------------------------
create_frontend_bucket() {
  header "STEP 3/5: S3 WEBSITE BUCKET"
  step "Ensuring S3 website bucket ($FRONTEND_BUCKET)..."
  if ! aws s3 ls "s3://$FRONTEND_BUCKET" --region "$AWS_REGION" >/dev/null 2>&1; then
    if [ "$AWS_REGION" = "us-east-1" ]; then
      aws s3api create-bucket --bucket "$FRONTEND_BUCKET" --region "$AWS_REGION" >/dev/null
    else
      aws s3api create-bucket --bucket "$FRONTEND_BUCKET" --region "$AWS_REGION" \
        --create-bucket-configuration "LocationConstraint=$AWS_REGION" >/dev/null
    fi
    aws s3api put-public-access-block --bucket "$FRONTEND_BUCKET" \
      --public-access-block-configuration "BlockPublicAcls=false,IgnorePublicAcls=false,BlockPublicPolicy=false,RestrictPublicBuckets=false" \
      --region "$AWS_REGION" >/dev/null
    cat > /tmp/arecanut-bucket-policy.json <<POLEOF
{"Version":"2012-10-17","Statement":[{"Sid":"PublicRead","Effect":"Allow","Principal":"*","Action":"s3:GetObject","Resource":"arn:aws:s3:::$FRONTEND_BUCKET/*"}]}
POLEOF
    aws s3api put-bucket-policy --bucket "$FRONTEND_BUCKET" \
      --policy file:///tmp/arecanut-bucket-policy.json --region "$AWS_REGION" >/dev/null
    aws s3 website "s3://$FRONTEND_BUCKET" --index-document index.html --error-document index.html --region "$AWS_REGION"
    ok "Bucket created & configured as static website"
  else
    ok "Bucket already exists"
  fi
  S3_WEBSITE_DOMAIN="$FRONTEND_BUCKET.s3-website.$AWS_REGION.amazonaws.com"
  ok "S3 website origin -> $S3_WEBSITE_DOMAIN"
}

# ---------------------------------------------------------------------------
# STEP 4: CLOUDFRONT (S3 default + EC2 for /api/*)
# ---------------------------------------------------------------------------
deploy_cloudfront() {
  header "STEP 4/5: CLOUDFRONT CDN"

  # Idempotent: reuse an existing distribution with our comment
  local existing
  existing=$(aws cloudfront list-distributions \
    --query "DistributionList.Items[?Comment=='Arecanut Auction'].Id | [0]" --output text 2>/dev/null || true)
  if [ -n "$existing" ] && [ "$existing" != "None" ]; then
    CF_DIST_ID="$existing"
    CF_DOMAIN=$(aws cloudfront get-distribution --id "$existing" --query 'Distribution.DomainName' --output text)
    ok "Reusing CloudFront $CF_DIST_ID -> https://$CF_DOMAIN"
    return
  fi

  local caller="arecanut-$(date +%s)"
  cat > /tmp/arecanut-cf.json <<CFEOF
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
        "DomainName": "$S3_WEBSITE_DOMAIN",
        "CustomOriginConfig": { "HTTPPort": 80, "HTTPSPort": 443, "OriginProtocolPolicy": "http-only", "OriginSslProtocols": { "Quantity": 1, "Items": ["TLSv1.2"] } }
      },
      {
        "Id": "ec2-api",
        "DomainName": "$EC2_PUBLIC_DNS",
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
CFEOF

  step "Creating CloudFront distribution..."
  if ! aws cloudfront create-distribution --distribution-config file:///tmp/arecanut-cf.json \
       >/tmp/arecanut-cf-out.json 2>/tmp/arecanut-cf-err.txt; then
    cat /tmp/arecanut-cf-err.txt >&2
    die "CloudFront creation failed."
  fi
  # Look the new distribution up by its comment (robust; avoids parsing raw JSON)
  CF_DIST_ID=$(aws cloudfront list-distributions \
    --query "DistributionList.Items[?Comment=='Arecanut Auction'].Id | [0]" --output text)
  CF_DOMAIN=$(aws cloudfront get-distribution --id "$CF_DIST_ID" --query 'Distribution.DomainName' --output text)
  [ -n "$CF_DOMAIN" ] && [ "$CF_DOMAIN" != "None" ] || die "Could not resolve CloudFront domain after create."
  ok "CloudFront created -> https://$CF_DOMAIN (id $CF_DIST_ID)"
  echo -e "  ${GRAY}(CloudFront takes ~15 min to fully deploy worldwide)${NC}"
}

# ---------------------------------------------------------------------------
# STEP 5: BUILD & PUBLISH FRONTEND
# ---------------------------------------------------------------------------
publish_frontend() {
  local api_url="$1"
  header "STEP 5/5: BUILD & PUBLISH FRONTEND"
  step "Building React app (VITE_API_URL=$api_url)..."
  # Remove node_modules + lock so the correct platform binaries install
  # (avoids the npm optional-dependency bug: @rollup/rollup-<platform> missing)
  ( cd client \
    && echo "VITE_API_URL=$api_url" > .env.production \
    && rm -rf node_modules package-lock.json \
    && npm install \
    && npm run build ) || die "Frontend build failed."
  ok "Frontend built"

  step "Uploading build to S3..."
  aws s3 sync client/dist "s3://$FRONTEND_BUCKET" --delete --region "$AWS_REGION" >/dev/null
  ok "Uploaded -> http://$S3_WEBSITE_DOMAIN"
}

# ---------------------------------------------------------------------------
# MAIN
# ---------------------------------------------------------------------------
header "ARECANUT AUCTION - SINGLE-SCRIPT AWS DEPLOYMENT"

check_prerequisites

VPC_ID=$(aws ec2 describe-vpcs --filters "Name=isDefault,Values=true" \
  --query 'Vpcs[0].VpcId' --output text --region "$AWS_REGION")
[ -n "$VPC_ID" ] && [ "$VPC_ID" != "None" ] || die "No default VPC found in $AWS_REGION."
ok "Default VPC $VPC_ID"

[ -n "$JWT_SECRET" ] || JWT_SECRET=$(rand_alnum 32)

echo -e "\nPlan:"
echo "  Region        : $AWS_REGION"
echo "  RDS           : $RDS_DB_IDENTIFIER ($RDS_INSTANCE_CLASS, MySQL)"
echo "  EC2 API       : $EC2_INSTANCE_TYPE (Ubuntu 22.04 LTS)"
echo "  S3 frontend   : arecanut-frontend-<account>"
echo "  CloudFront    : S3 default + EC2 for /api/*"
echo -e "  Est. time     : ~25-30 min (RDS + CloudFront waits)\n"

if [ "${ARECANUT_AUTO_CONFIRM:-}" != "yes" ]; then
  read -r -p "This creates BILLABLE AWS resources. Proceed? (yes/no) " confirm
  [ "$confirm" = "yes" ] || die "Deployment cancelled."
fi

provision_database
deploy_backend
create_frontend_bucket
deploy_cloudfront
# Build the frontend pointing at the CloudFront URL (same-origin /api routing)
publish_frontend "https://$CF_DOMAIN"

header "DEPLOYMENT COMPLETE"
echo -e "${GREEN}Frontend (CloudFront) : https://$CF_DOMAIN${NC}"
echo -e "${GREEN}Frontend (S3 direct)  : http://$S3_WEBSITE_DOMAIN${NC}"
echo -e "${GREEN}API health check      : http://$EC2_PUBLIC_IP:$API_PORT/${NC}"
echo -e "${GREEN}Admin login           : admin@arecanut.com / adminpassword123${NC}"
echo ""
echo -e "${YELLOW}Notes:${NC}"
echo "  - CloudFront needs ~15 min to finish deploying before the https URL is live."
echo "  - EC2 needs ~2-3 min after launch to finish installing & starting the API."
echo "  - Tear everything down with: ./cleanup.sh"
