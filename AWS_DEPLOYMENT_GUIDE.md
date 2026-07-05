# AWS Deployment Guide - Arecanut Auction

This guide deploys the existing React (Vite) + Node/Express + MySQL app on AWS with a production-style architecture that demonstrates many AWS services.

## Services used

Core (required):

- Amazon S3 (frontend static hosting)
- Amazon CloudFront (CDN + HTTPS)
- AWS Elastic Beanstalk (Node.js API)
- Amazon RDS for MySQL (database)
- Amazon VPC + Security Groups (network isolation)
- IAM (roles and permissions)
- Amazon CloudWatch Logs (API logs)

Optional (to increase AWS coverage):

- AWS Certificate Manager (ACM) for HTTPS + custom domains
- Amazon Route 53 for DNS
- AWS Secrets Manager or SSM Parameter Store for secrets
- Amazon EventBridge + AWS Lambda for scheduled auction jobs
- AWS CodePipeline + CodeBuild for CI/CD
- AWS CloudWatch Alarms and Dashboard

## Architecture (high level)

```mermaid
flowchart LR
  users((Users)) --> cf[CloudFront]
  cf --> s3[(S3 - React build)]
  cf --> api[Elastic Beanstalk - Node API]
  api --> rds[(RDS MySQL)]
  api --> cw[CloudWatch Logs]
  sm[Secrets Manager/SSM] --> api
  r53[Route 53] --> cf
  r53 --> api
  eb[EventBridge] --> lambda[Lambda]
  lambda --> api
```

## Prerequisites

- AWS account with access to S3, CloudFront, RDS, Elastic Beanstalk, IAM, CloudWatch
- AWS CLI installed and configured
- EB CLI installed (optional but recommended)
- Python 3.9+ and `pip` (required only if you install EB CLI)
- Node.js 18+ and npm
- This repository cloned locally

## Free Tier + credits guidance

Free Tier and welcome credits should be enough for a class project demo. To keep costs minimal:

- **Elastic Beanstalk**: choose **Single instance** environment (NOT "Load balanced") to avoid ALB hourly charges; use `t3.micro` or `t2.micro` (Free Tier-eligible in many regions). Single-instance means you pick a single EC2 instance, no auto-scaling or load balancer — you'll make this choice explicitly when running `eb create` or creating the environment in the console.
- **RDS MySQL**: use `db.t3.micro` or `db.t4g.micro` (Free Tier-eligible in many regions), **Single-AZ, no Multi-AZ**, 20 GB storage, no read replicas.
- **S3 + CloudFront**: both have Free Tier allowances; keep storage and traffic low.
- **Default to skipping for a pure free-tier showcase**: Route 53 (domain + hosted zone costs money), custom ACM certificate (only useful with Route 53), NAT Gateway (hourly cost — use default VPC public subnets), Secrets Manager (per-secret monthly cost), EventBridge + Lambda (in-process `node-cron` already handles this for one instance), CodePipeline/CodeBuild (manual `eb deploy` and `aws s3 sync` are free and sufficient).
- **Recommended**: create one **AWS Budget** with an email alert (free) so you know immediately if something unexpected charges you.

Tip: Free Tier rules change by region and time. Check the [AWS Free Tier page](https://aws.amazon.com/free/) and your **Billing > Free Tier Usage** page before and after deploying to confirm you're still eligible.

## External dependencies and accounts

- **Cloudinary account** if you keep image upload features (uses credentials in [server/config/cloudinary.js](server/config/cloudinary.js)).
- **Domain name** only if you want a custom URL with Route 53 + ACM.
- **Email** for alarm notifications (SNS will send to your email).

## Environment variables (backend)

Set these in Elastic Beanstalk environment properties or via Secrets Manager/SSM:

- `DB_HOST` (RDS endpoint, e.g., `mydb.abc123.us-east-1.rds.amazonaws.com`)
- `DB_PORT` (default `3306`)
- `DB_NAME` (e.g., `arecanut_auction`)
- `DB_USER`
- `DB_PASSWORD`
- `DB_SSL` (optional, default is SSL enabled; set to `false` only for local non-TLS MySQL)
- `CORS_ORIGIN` (frontend domain URL, e.g., your CloudFront distribution or S3 static website URL; comma-separated if multiple origins)
- `JWT_SECRET`
- `CLOUDINARY_CLOUD_NAME` (if image upload is used)
- `CLOUDINARY_API_KEY`
- `CLOUDINARY_API_SECRET`
- `IMAGE_CLEANUP_DAYS` (optional, default `90`)
- `NODE_ENV=production`

Notes:

- The app reads MySQL settings from `DB_*` variables in [server/config/database.js](server/config/database.js). Alternatively, you can use `AIVEN_SERVICE_URI` (a full MySQL connection string) if your database is hosted on Aiven or a similar provider — only one method is needed. `AIVEN_SERVICE_URI` takes precedence if both are set.
- `DB_SSL` defaults to enabled for RDS security; no changes to RDS parameter groups are needed.
- `PORT` is managed by Elastic Beanstalk; no need to set it.

## Step 1: Create RDS MySQL

1. Open **RDS > Create database**.
2. Engine: **MySQL** (choose a Free Tier-eligible version, e.g., MySQL 8.0 or 5.7 if available in your region).
3. DB instance class: **db.t3.micro** or **db.t4g.micro** (whichever is Free Tier-eligible in your region).
4. DB instance identifier: `arecanut-mysql-prod`.
5. Set master username/password (e.g., `admin` / a strong password).
6. Storage: **20 GB** (Free Tier eligible).
7. **Availability & durability**: Select **Single-AZ** (not Multi-AZ) to stay within Free Tier.
8. Create or select a VPC (default VPC is OK for class projects).
9. **Security group**: Create a new security group for RDS (e.g., `arecanut-rds-sg`). After creating the RDS instance, edit this security group:
   - Add an **inbound rule**: Protocol **MySQL/Aurora (3306)**, source = **Elastic Beanstalk security group** (created in Step 2). This allows EB instances to reach RDS.
10. No read replicas, no backups beyond the default — keep it simple for a demo.
11. Save the **DB endpoint** (e.g., `arecanut-mysql-prod.abc123.us-east-1.rds.amazonaws.com`) and **credentials** for Step 2.

Note: With the SSL fix in the app code, RDS will use SSL by default — no extra RDS parameter-group changes are needed.

Tip: Store credentials in **Secrets Manager** and reference them in EB env settings if you want extra security (optional for a demo; plain EB environment variables are fine).

## Step 2: Deploy the backend (Elastic Beanstalk)

### Option A: EB CLI (recommended)

From the `server/` folder:

```bash
cd server
npm install

# Initialize EB (choose region, Node.js platform, and create a new application)
# When prompted for "Select a platform branch", choose Node.js 18 running on 64bit Amazon Linux 2023 (matches server/package.json engines field)
eb init

# Create environment
# When prompted for "Load Balanced or Single Instance", choose SINGLE INSTANCE (not "Load balanced") to stay within Free Tier
eb create arecanut-api-prod

# Set environment variables (replace ... with actual values from RDS step)
eb setenv \
  DB_HOST=<your-rds-endpoint> \
  DB_PORT=3306 \
  DB_NAME=arecanut_auction \
  DB_USER=<your-db-user> \
  DB_PASSWORD=<your-db-password> \
  CORS_ORIGIN=<your-cloudfront-url> \
  JWT_SECRET=<generate-a-strong-random-string> \
  CLOUDINARY_CLOUD_NAME=<your-cloud-name> \
  CLOUDINARY_API_KEY=<your-api-key> \
  CLOUDINARY_API_SECRET=<your-api-secret> \
  NODE_ENV=production

# Deploy
eb deploy
```

### Option B: AWS Console

1. Create Elastic Beanstalk application (Node.js platform).
2. When creating an environment, select **Single instance** (not "Load balanced") for Free Tier eligibility.
3. Choose **Node.js 18 running on 64bit Ubuntu** platform branch.
4. Upload the `server/` folder as the application source bundle.
5. Configure environment properties with the variables listed above (DB settings, JWT, Cloudinary, CORS_ORIGIN).
6. Deploy.

### IAM permissions

EB automatically creates a default instance profile (`aws-elasticbeanstalk-ec2-role`) with basic permissions. No extra IAM permissions are needed for this app — it doesn't access S3 buckets, SQS queues, or other AWS services directly.

### Health check

Set the EB health check path to `/` since the app returns a 200 response there.

### Logs

Enable **log streaming to CloudWatch** in the EB environment.

## Step 3: Seed the admin user

The admin account is created by `server/create_admin.js`.

Option A: Run locally with RDS credentials in your environment.

Option B (recommended for EB):

```bash
cd server
# eb ssh
# node create_admin.js
```

Default admin credentials:

- Email: `admin@arecanut.com`
- Password: `adminpassword123`

Change the password after first login.

## Step 4: Frontend build and deploy (S3 + CloudFront)

### 1) Configure API URL

Edit `client/.env.production` (already in the repo as a template) and set the API URL to your EB environment domain:

```env
VITE_API_URL=https://arecanut-api-prod.us-east-1.elasticbeanstalk.com
```

Replace the domain with your actual EB endpoint. The frontend reads this value in [client/src/config/api.js](client/src/config/api.js).

### 2) Build

```bash
cd client
npm install
npm run build
```

### 3) S3 bucket

1. Create a bucket, e.g., `arecanut-frontend-prod`.
2. **Do NOT** enable public access — CloudFront will access it via Origin Access Control (OAC).
3. Upload `client/dist` to the bucket:

```bash
cd client/dist
aws s3 sync . s3://arecanut-frontend-prod --delete
```

### 4) CloudFront

1. Create a CloudFront distribution with the S3 bucket as origin.
2. Under **Origin > S3 bucket > Origin access control settings**, select **Create new control** (or use an existing one). This allows CloudFront to access S3 without making the bucket public.
3. Complete the distribution creation. CloudFront will prompt you to update the S3 bucket policy — copy the policy CloudFront generates and apply it to the bucket.
4. Return to the distribution and set:
   - **Default root object**: `index.html`
   - **Add custom error responses** for SPA routing:
     - 403 -> `/index.html` (HTTP 200)
     - 404 -> `/index.html` (HTTP 200)

### 5) Cache invalidation (after new deployments)

```bash
aws cloudfront create-invalidation --distribution-id <DIST_ID> --paths "/*"
```

## Step 5: Custom domain + HTTPS — OPTIONAL (Route 53 + ACM)

**Skip this step for a free-tier demo.** This step costs money (Route 53 hosted zone ~$0.50/month + domain registration). Only do this if you want a real domain for your showcase.

If you proceed, this approach keeps a single custom domain for the frontend and avoids an extra API subdomain.

### 5.1 Create hosted zone and move DNS

1. In **Route 53 > Hosted zones**, create a public hosted zone for your root domain (for example, `example.com`).
2. Copy the four **NS** records from the hosted zone.
3. In **GoDaddy**, replace the domain nameservers with the Route 53 NS records.
4. Wait for DNS propagation (usually minutes to a few hours).

### 5.2 Request ACM certificate (CloudFront only)

Request the certificate in **us-east-1** for `example.com` and `www.example.com`.
Use **DNS validation** and create the CNAME records in Route 53.

### 5.3 Create Route 53 records (frontend)

- `A`/`AAAA` Alias for `example.com` -> CloudFront distribution
- `A`/`AAAA` Alias for `www` -> CloudFront distribution

### 5.4 Route API calls through the same CloudFront distribution

To avoid mixed-content errors (HTTPS frontend calling HTTP API), route `/api/*` to the EB origin:

1. Add a second **origin** in CloudFront pointing to your EB environment URL.
2. Create a **behavior** for path pattern `/api/*`:
   - Cache policy: **CachingDisabled**
   - Origin request: forward **all headers, cookies, and query strings**
   - Allowed methods: **GET, HEAD, OPTIONS, PUT, POST, PATCH, DELETE**

### 5.5 Attach the certificate

In CloudFront, add alternate domain names (`example.com`, `www.example.com`) and select the ACM cert (us-east-1).

### 5.6 Update frontend API URL

Update `client/.env.production` to use the same domain:

```env
VITE_API_URL=https://example.com
```

Then rebuild and redeploy the frontend.

## Step 6: Monitoring and budgets

**Recommended (free):**

- Create an **AWS Budget** with an email alert so you know immediately if costs exceed expected limits. Go to **Billing > Budgets > Create budget**, set a monthly limit (e.g., $5 or $10), and add an email alert. This takes 2 minutes and prevents surprises.

**Optional (adds complexity, not needed for a demo):**

- **CloudWatch Logs**: enable EB log streaming in the environment configuration to see API request logs.
- **CloudWatch Metrics & Alarms**: set up CPU, 5xx error, or latency alarms with SNS email notifications. Only if you want to showcase monitoring.

## Step 7: Scheduled jobs — OPTIONAL (EventBridge + Lambda)

**For a single-instance EB demo, you don't need this step.** The app already uses `node-cron` in [server/index.js](server/index.js) to close expired auctions every minute — it's free and sufficient.

**When would you use EventBridge + Lambda?** Only if you scale EB to multiple instances (which you won't in Free Tier) and need to ensure the cron job runs only once across all instances. For a single-instance demo, the built-in cron is perfectly fine.

**If you want to showcase this anyway:**

- Create an **EventBridge** rule that runs on a schedule.
- Trigger a **Lambda** function that calls a protected API endpoint (or directly runs a DB procedure) to close auctions.
- Disable the `node-cron` code in the API to avoid duplicate runs.

This demonstrates serverless scheduling but adds complexity and is entirely optional for this project.

## Step 8: CI/CD — OPTIONAL (CodePipeline + CodeBuild)

**For a demo, skip this step.** Manual commands are simpler:

- To redeploy the backend: `cd server && eb deploy`
- To redeploy the frontend: `cd client && npm run build && aws s3 sync dist s3://arecanut-frontend-prod --delete && aws cloudfront create-invalidation --distribution-id <DIST_ID> --paths "/*"`

These are free and sufficient for a one-off showcase.

**If you want to showcase automated CI/CD:**

Use **CodePipeline + CodeBuild** with two build stages:

1. **Frontend** build -> upload to S3 -> invalidate CloudFront
2. **Backend** build -> deploy to Elastic Beanstalk

Minimal frontend buildspec (CodeBuild):

```yaml
version: 0.2
phases:
  install:
    runtime-versions:
      nodejs: 18
    commands:
      - cd client
      - npm ci
  build:
    commands:
      - npm run build
artifacts:
  files:
    - "**/*"
  base-directory: client/dist
```

Backend buildspec can zip the `server/` folder and deploy to EB. CodeBuild uses free-tier minutes, but this step is entirely optional for a demo.

## Validation checklist

- Frontend loads via CloudFront URL.
- No browser console CORS errors (verify `CORS_ORIGIN` is set to your frontend domain in EB environment variables).
- Login/register requests succeed.
- `GET /` on API returns 200.
- DB records created in RDS.
- Admin login works; auctions close as expected.
- CloudWatch logs show API requests and cron activity (if log streaming is enabled).

## Troubleshooting

- **CORS errors**: verify `CORS_ORIGIN` environment variable is set in EB to your CloudFront domain (or S3 static website URL). Leave it empty to allow all origins (permissive for testing).
- **DB connection errors**: verify RDS endpoint, security group inbound rules (MySQL 3306 from EB SG), and DB credentials. If using discrete `DB_*` variables, ensure `DB_SSL` is not explicitly set to `false` unless connecting to a local non-TLS MySQL.
- **Missing images**: ensure Cloudinary environment variables (`CLOUDINARY_CLOUD_NAME`, `CLOUDINARY_API_KEY`, `CLOUDINARY_API_SECRET`) are set in EB environment variables.
- **SPA 404s**: verify CloudFront custom error response for 404 -> `/index.html` (HTTP 200).
- **Slow response**: for a single-instance `t3.micro`, network latency to RDS is usually fine; if noticeably slow, check RDS **Connections** metric in CloudWatch to see if there are connection pool issues.

## Cost control and cleanup

**Before you leave this deployed, verify you're still in Free Tier:**

- Go to **Billing > Free Tier** in the AWS console.
- Confirm each service (RDS, EB, S3, CloudFront) shows usage within the free allowance.
- If a service shows you've exceeded free limits, delete that resource immediately.

**When done with the demo:**

- Stop or delete the EB environment (go to **Elastic Beanstalk > Environments > arecanut-api-prod > Actions > Delete**)
- Delete the RDS database (go to **RDS > Databases > arecanut-mysql-prod > Actions > Delete**, uncheck "Create final backup")
- Delete the CloudFront distribution (go to **CloudFront > Distributions**, select your distribution, **Actions > Disable and delete**)
- Delete the S3 bucket (go to **S3**, select `arecanut-frontend-prod`, **Empty** the bucket, then **Delete**)
- Verify in **Billing > Free Tier** that all usage drops to zero.

These steps ensure you don't incur ongoing charges after the demo.
