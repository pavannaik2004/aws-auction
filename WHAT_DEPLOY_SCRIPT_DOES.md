# What the Deploy.sh Script Actually Does

This document explains every step the deployment script performs to get your app running on AWS.

---

## 📊 High-Level Overview

The script does **3 main things** in this order:

```
1. Deploy Backend to Elastic Beanstalk (EB)
        ↓
2. Seed Admin User in Database
        ↓
3. Deploy Frontend to S3
```

---

## 🔍 Detailed Breakdown

### **STEP 1: DEPLOY BACKEND TO ELASTIC BEANSTALK (5-10 minutes)**

#### What happens:

```bash
cd server
npm install --production
```
- Goes into the `server/` folder
- Installs **only production dependencies** (excludes nodemon, test tools, etc.)
- Creates `node_modules/` with Express, Sequelize, MySQL, Cloudinary, etc.

#### Create/Update EB Application:

```bash
eb init -p "Node.js 18 running on 64bit Ubuntu" "arecanut-auction" --region "ap-south-1"
```
- Creates an Elastic Beanstalk application called `arecanut-auction`
- Selects Node.js 18 platform on Ubuntu OS (matches your `package.json` engines field)
- Sets region to `ap-south-1` (Mumbai)
- Creates a `.elasticbeanstalk/config.yml` file locally (for EB CLI)

#### Create EB Environment:

```bash
eb create "arecanut-api-prod" \
  --instance-type t3.micro \
  --scale 1 \
  --envvars "DB_HOST=...,DB_PORT=...,JWT_SECRET=...,etc"
```
- Creates an **EC2 instance** (t3.micro, Free Tier eligible) running Node.js
- Sets it to **single instance** (no load balancer, no auto-scaling)
- Automatically creates security group and IAM role for the instance
- **Sets all environment variables** (DB, JWT, Cloudinary) on the instance

**What AWS creates behind the scenes:**
- ✅ 1x EC2 instance running Amazon Linux 2023
- ✅ Security group (firewall rules)
- ✅ IAM instance profile (permissions for the instance)
- ✅ Elastic IP address
- ✅ EB-generated domain (e.g., `arecanut-api-prod.ap-south-1.elasticbeanstalk.com`)

#### Deploy Code to EB:

```bash
eb deploy
```
- Zips up the `server/` folder
- Uploads to EB
- EB pulls your code onto the EC2 instance
- Runs `npm start` (which runs `node index.js`)
- Your API is now live at `http://arecanut-api-prod.ap-south-1.elasticbeanstalk.com`

**Result:** Your backend is running on AWS! ✅

---

### **STEP 2: SEED ADMIN USER IN DATABASE (1 minute)**

#### What happens:

```bash
eb ssh -c "cd /var/app/current && node create_admin.js"
```

This command:
1. **SSHes into the running EC2 instance** (EB CLI handles authentication)
2. **Navigates** to `/var/app/current` (where your code lives on the instance)
3. **Runs** `node create_admin.js` which:
   - Connects to your RDS database using the env vars set earlier
   - Creates a default admin user:
     - Email: `admin@arecanut.com`
     - Password: `adminpassword123`
   - Syncs database schema (creates tables if they don't exist)

**Result:** You can now log in to the app with admin credentials! ✅

---

### **STEP 3: DEPLOY FRONTEND TO S3 (2-5 minutes)**

#### Build React App:

```bash
cd client
npm install
npm run build
```
- Installs frontend dependencies (React, Vite, Tailwind, etc.)
- Runs `vite build`
- Creates optimized production bundle in `client/dist/`
- Minifies JavaScript, CSS, images
- Output: ~100-500 KB of static files ready to serve

#### Create S3 Bucket:

```bash
aws s3 mb "s3://arecanut-frontend-prod" --region "ap-south-1"
```
- Creates an S3 bucket to hold your frontend files
- Bucket name must be globally unique (includes your project name)

#### Block Public Access:

```bash
aws s3api put-public-access-block \
  --bucket "arecanut-frontend-prod" \
  --public-access-block-configuration "BlockPublicAcls=true,..."
```
- Makes the S3 bucket **private**
- Blocks all public access
- Only CloudFront can access it (via Origin Access Control)

#### Upload Files to S3:

```bash
aws s3 sync dist "s3://arecanut-frontend-prod" --delete
```
- Uploads all files from `client/dist/` to S3
- `--delete` flag removes any old files not in the new build
- Each file gets uploaded with caching headers

**Example files uploaded:**
- `index.html` (entry point)
- `assets/index-abc123.js` (bundled React code)
- `assets/index-def456.css` (bundled Tailwind CSS)
- `public/favicon.ico`, `logo.png`, etc.

#### Invalidate CloudFront Cache (Optional):

```bash
aws cloudfront create-invalidation --distribution-id "<ID>" --paths "/*"
```
- If you have a CloudFront distribution, clears its cache
- Forces it to fetch fresh files from S3
- (Skipped if `CLOUDFRONT_DIST_ID` is empty)

**Result:** Your frontend is hosted on S3! ✅

---

## 🎯 Full Workflow Summary

```
┌─────────────────────────────────────────────────────┐
│                  Your Local Machine                  │
│  ┌──────────────────────────────────────────────┐   │
│  │  1. npm install (server)                     │   │
│  │  2. eb init (create EB app)                  │   │
│  │  3. eb create (create EC2 instance)          │   │
│  │  4. eb deploy (upload & start Node.js)       │   │
│  │  5. eb ssh (connect & seed admin)            │   │
│  │  6. npm install (client)                     │   │
│  │  7. npm run build (create dist/)             │   │
│  │  8. aws s3 sync (upload to S3)               │   │
│  └──────────────────────────────────────────────┘   │
└─────────────────────────────────────────────────────┘
                         ↓
┌─────────────────────────────────────────────────────────────────┐
│                     AWS Cloud (ap-south-1)                      │
│  ┌───────────────────────────────────────────────────────────┐  │
│  │                  Elastic Beanstalk                        │  │
│  │  ┌────────────────────────────────────────────────────┐   │  │
│  │  │  EC2 Instance (t3.micro)                           │   │  │
│  │  │  ┌──────────────────────────────────────────────┐  │   │  │
│  │  │  │  Node.js 18                                  │  │   │  │
│  │  │  │  Running: node index.js (Express API)        │  │   │  │
│  │  │  │  Env Vars: DB_HOST, JWT_SECRET, etc.         │  │   │  │
│  │  │  │  URL: arecanut-api-prod.ap-south-1...        │  │   │  │
│  │  │  └──────────────────────────────────────────────┘  │   │  │
│  │  │  Connects to →                                      │   │  │
│  │  │                └─→ RDS MySQL (arecanut-mysql-prod)  │   │  │
│  │  └────────────────────────────────────────────────────┘   │  │
│  └───────────────────────────────────────────────────────────┘  │
│                                                                   │
│  ┌───────────────────────────────────────────────────────────┐  │
│  │                 S3 Static Hosting                         │  │
│  │  ┌────────────────────────────────────────────────────┐   │  │
│  │  │  Bucket: arecanut-frontend-prod                    │   │  │
│  │  │  Files: index.html, JS, CSS, images               │   │  │
│  │  │  Access: Private (via CloudFront only)            │   │  │
│  │  │  URL: s3://arecanut-frontend-prod (not public)    │   │  │
│  │  └────────────────────────────────────────────────────┘   │  │
│  └───────────────────────────────────────────────────────────┘  │
│                                                                   │
│  Optional: CloudFront CDN in front of S3 ↑                      │
└─────────────────────────────────────────────────────────────────┘
```

---

## 🌐 After Deployment - How Everything Connects

### **User visits your app:**

1. **User browser** → `https://your-cloudfront-domain.com`
2. **CloudFront** fetches from S3 → `s3://arecanut-frontend-prod/index.html`
3. **Browser loads React app** (JavaScript executes)
4. **React app** makes API calls to → `https://arecanut-api-prod.ap-south-1.elasticbeanstalk.com/api/...`
5. **EB instance** (EC2) handles request with Node.js/Express
6. **Express API** queries → RDS MySQL database
7. **Database response** → sent back to browser
8. **React updates UI** with auction data

---

## 📋 Resources Created

After the script completes, you'll have:

### **In AWS:**
- 1x Elastic Beanstalk Application
- 1x Elastic Beanstalk Environment (with 1 EC2 instance)
- 1x EC2 Security Group
- 1x EC2 Instance (t3.micro)
- 1x IAM Instance Profile
- 1x S3 Bucket
- (Optional) 1x CloudFront Distribution
- (Optional) 1x Route 53 Hosted Zone

### **In your Database:**
- Admin user: `admin@arecanut.com` / `adminpassword123`
- Database schema (tables for users, auctions, bids, etc.)

### **On your Computer:**
- `.elasticbeanstalk/config.yml` (EB configuration)
- `node_modules/` folders (in server/ and client/)
- `client/dist/` (React build output)

---

## ⏱️ How Long Does It Take?

| Step | Time | What to Watch |
|------|------|---------------|
| Prerequisites check | 30 sec | ✅ AWS CLI works? Credentials valid? |
| Backend install | 1-2 min | 📦 npm installing packages |
| EB app creation | 1 min | ⚙️ Creating EB application |
| EB environment creation | 5-10 min | ⏳ EC2 instance launching, health checks |
| Backend deploy | 2-3 min | 🚀 Uploading & starting Node.js |
| Admin seeding | 1 min | 👤 Creating default admin user |
| Frontend install | 1-2 min | 📦 npm installing React packages |
| Frontend build | 1-2 min | 🏗️ Vite building production bundle |
| S3 upload | 1-2 min | ☁️ Uploading files to S3 |
| **Total** | **15-25 min** | ✅ App live on AWS |

---

## 🛑 If Something Goes Wrong

The script has error checking (`set -e` means it exits on error).

**If it stops, check:**

1. **AWS CLI error?**
   ```bash
   aws sts get-caller-identity
   ```
   - Credentials misconfigured or expired

2. **EB CLI error?**
   ```bash
   pip install awsebcli
   ```

3. **RDS connection error?**
   - Verify `DB_HOST`, `DB_USER`, `DB_PASSWORD` are correct
   - Check RDS security group allows MySQL from EB

4. **Cloudinary error?**
   - Verify credentials are copied exactly from Cloudinary console

5. **S3 error?**
   - Bucket name might already be taken (globally unique)
   - Change `S3_BUCKET_NAME` to something unique

---

## 🧹 After Deployment

Once it's done:

- ✅ **Test the backend:** Open `http://arecanut-api-prod.ap-south-1.elasticbeanstalk.com` in browser
- ✅ **Log in:** Use `admin@arecanut.com` / `adminpassword123`
- ✅ **Test features:** Create auctions, place bids, verify CORS works
- ✅ **View logs:** `eb logs`
- ✅ **SSH into instance:** `eb ssh`
- ✅ **When done:** Run `bash cleanup.sh` to delete everything (irreversible!)

---

## Summary

**The script automates what would normally take 2-3 hours of manual AWS console clicks and CLI commands into a single command that takes 15-25 minutes.** 🎉

It handles:
- Infrastructure provisioning (EC2, security groups, IAM)
- Code deployment (uploading, running npm start)
- Database seeding (creating admin user)
- Frontend build & deployment (React → S3)
- Environment variable configuration
- All error checking and validation

All you have to do is provide a few configuration values and hit enter! 🚀
