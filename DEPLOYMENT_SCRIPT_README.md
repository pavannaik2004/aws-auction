# Automated Deployment Scripts

This repository includes automated deployment scripts that handle the entire AWS deployment process in one command.

## Quick Start

### Prerequisites

- **AWS CLI** installed and configured: `pip install awscli` then `aws configure`
- **EB CLI** installed (optional but recommended): `pip install awsebcli`
- **Node.js 18+** installed
- **npm** installed
- An AWS account with RDS database already created (see [AWS_DEPLOYMENT_GUIDE.md](AWS_DEPLOYMENT_GUIDE.md) for RDS setup)

### Choose Your Script

Pick one based on your operating system:

#### **On Mac/Linux/Git Bash:**
```bash
bash deploy.sh
```

#### **On Windows PowerShell:**
```powershell
powershell -ExecutionPolicy Bypass -File deploy.ps1
```

## What the Scripts Do

The deployment script automates these steps:

1. **Backend Deployment**
   - Installs Node dependencies
   - Initializes Elastic Beanstalk application (if needed)
   - Creates EB environment with `t3.micro` instance (Free Tier eligible)
   - Sets all environment variables (DB, JWT, Cloudinary, CORS, etc.)
   - Deploys the backend to EB

2. **Admin User Seeding**
   - SSHes into the EB instance
   - Runs `create_admin.js` to create the default admin user
   - Default credentials: `admin@arecanut.com` / `adminpassword123`

3. **Frontend Build & Deploy**
   - Installs React/Vite dependencies
   - Builds the production frontend
   - Creates S3 bucket (if needed)
   - Blocks public access on S3 (CloudFront will access it)
   - Uploads built frontend to S3
   - Invalidates CloudFront cache (if distribution ID is provided)

## Configuration

**Edit the top of the script with your values:**

### For `deploy.sh` (Bash):
```bash
AWS_REGION="us-east-1"
EB_APP_NAME="arecanut-auction"
EB_ENV_NAME="arecanut-api-prod"
S3_BUCKET_NAME="arecanut-frontend-prod"
DB_HOST="your-rds-endpoint.rds.amazonaws.com"
DB_PORT="3306"
DB_NAME="arecanut_auction"
DB_USER="admin"
DB_PASSWORD="your-password"
JWT_SECRET="generate-a-strong-random-string"
CLOUDINARY_CLOUD_NAME="your-cloud-name"
CLOUDINARY_API_KEY="your-api-key"
CLOUDINARY_API_SECRET="your-api-secret"
CORS_ORIGIN="your-cloudfront-url-or-s3-domain"
CLOUDFRONT_DIST_ID=""  # Fill in after first deployment
```

### For `deploy.ps1` (PowerShell):
Same variables, just PowerShell syntax.

## Running the Script

### Bash (Mac/Linux/Git Bash):

```bash
cd "path/to/Arecanut auction"
bash deploy.sh
```

The script will:
1. Check prerequisites
2. Prompt for any missing configuration values (interactive mode)
3. Show you a summary of what will be deployed
4. Ask for confirmation before proceeding
5. Deploy backend, frontend, and seed the admin user
6. Print validation steps

### PowerShell (Windows):

```powershell
cd "path\to\Arecanut auction"
powershell -ExecutionPolicy Bypass -File deploy.ps1
```

## Interactive Mode

If you leave configuration variables empty in the script, you'll be prompted interactively:

```
Some configuration variables are empty. Please provide them:
Enter RDS Database Host (e.g., mydb.abc123.us-east-1.rds.amazonaws.com): mydb.c9akciq...us-east-1.rds.amazonaws.com
Enter Database User: admin
Enter Database Password: ••••••••
Enter JWT Secret (or press Enter to generate one): [generates random secret]
...
Proceed with deployment? (yes/no): yes
```

## Output Example

```
========================================
ARECANUT AUCTION - AUTOMATED AWS DEPLOYMENT
========================================

▶ Checking prerequisites...
✓ AWS CLI is installed
✓ AWS credentials are configured
✓ Configuration variables are set

Configuration:
  AWS Region: us-east-1
  EB App: arecanut-auction
  EB Environment: arecanut-api-prod
  S3 Bucket: arecanut-frontend-prod
  Database: arecanut_auction

Proceed with deployment? (yes/no): yes

========================================
STEP 1: DEPLOYING BACKEND TO ELASTIC BEANSTALK
========================================

▶ Installing backend dependencies...
✓ Backend dependencies installed

▶ Initializing EB application...
...
✓ Backend deployed to EB

========================================
STEP 2: SEEDING ADMIN USER
========================================

▶ Creating admin user...
✓ Admin user created (email: admin@arecanut.com, password: adminpassword123)
...
```

## After Deployment

Once the script completes:

1. **Test the backend**: Visit your EB environment URL in a browser. You should see:
   ```
   Arecanut Auction API is running...
   ```

2. **Change the admin password**: Log in with `admin@arecanut.com` / `adminpassword123` and change it immediately.

3. **Check your frontend**: 
   - If you have a CloudFront distribution, visit it
   - If not yet, you'll need to create one pointing to your S3 bucket (see [AWS_DEPLOYMENT_GUIDE.md](AWS_DEPLOYMENT_GUIDE.md) Step 4)

4. **Monitor logs**:
   ```bash
   eb logs
   ```

5. **SSH into your instance**:
   ```bash
   eb ssh
   ```

## Troubleshooting

### "AWS credentials not configured"
```bash
aws configure
```
Enter your AWS Access Key ID, Secret Access Key, default region (us-east-1), and default output format (json).

### "EB CLI not found"
```bash
pip install awsebcli
```

### Deployment hangs
- Press `Ctrl+C` to cancel
- Check AWS console to see what's in progress
- Wait a few minutes and retry

### Database connection errors during `node create_admin.js`
- Verify your RDS database is reachable from the EB instance
- Check the RDS security group allows MySQL (3306) from EB's security group
- Verify `DB_HOST`, `DB_USER`, `DB_PASSWORD` are correct

### CORS errors in browser
- Make sure `CORS_ORIGIN` is set to your frontend domain
- If using CloudFront, set it to the CloudFront domain
- If using S3 directly, set it to the S3 static website URL

## Manual Deployment (Alternative)

If you prefer to deploy manually instead of using this script, follow [AWS_DEPLOYMENT_GUIDE.md](AWS_DEPLOYMENT_GUIDE.md) step-by-step.

## Redeploying (After Code Changes)

To redeploy after making changes to your code:

### Backend only:
```bash
cd server
eb deploy
```

### Frontend only:
```bash
cd client
npm run build
aws s3 sync dist s3://arecanut-frontend-prod --delete
aws cloudfront create-invalidation --distribution-id <YOUR_DIST_ID> --paths "/*"
```

### Both:
Run the deployment script again (it will update the existing EB environment and S3 bucket).

## Cleaning Up (Deleting All Resources)

When you're done with the demo and want to avoid AWS charges, use the cleanup script to delete everything automatically.

### Bash (Mac/Linux/Git Bash):
```bash
bash cleanup.sh
```

### PowerShell (Windows):
```powershell
powershell -ExecutionPolicy Bypass -File cleanup.ps1
```

### What cleanup.sh / cleanup.ps1 does:

1. ✅ Terminates Elastic Beanstalk environment
2. ✅ Deletes Elastic Beanstalk application
3. ✅ Empties and deletes S3 bucket
4. ✅ Deletes RDS database
5. ✅ Cleans up security groups
6. ⚠️ Disables CloudFront (requires manual deletion after 15 minutes)

### Important Notes:

- **The cleanup is irreversible** — all data will be permanently deleted
- The script will ask for confirmation: `Are you absolutely sure you want to delete everything? (type 'yes' to confirm)`
- RDS deletion takes 5-10 minutes
- EB environment termination takes 5-10 minutes
- CloudFront must be disabled for 15 minutes before you can delete it manually
- After cleanup, verify in **Billing > Free Tier** that all usage shows 0

### Cost Verification After Cleanup:

Go to **AWS Console > Billing > Free Tier Usage** and confirm:
- ✅ Elastic Beanstalk: 0%
- ✅ RDS: 0%
- ✅ S3: 0%
- ✅ CloudFront: 0%

If all show 0%, you're no longer incurring charges.
