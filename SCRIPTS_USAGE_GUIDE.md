# Deployment Scripts — Usage Guide

How to install the tools, configure, and run the deployment/cleanup scripts for Arecanut Auction.

This guide is the **end-to-end runbook**. For the meaning of each config value, see
[CONFIGURATION_GUIDE.md](CONFIGURATION_GUIDE.md). For creating the database, see
[RDS_SETUP_GUIDE.md](RDS_SETUP_GUIDE.md). For a line-by-line explanation of what the
deploy script does, see [WHAT_DEPLOY_SCRIPT_DOES.md](WHAT_DEPLOY_SCRIPT_DOES.md).

---

## The four scripts

| Script | Platform | Purpose |
|--------|----------|---------|
| [deploy.sh](deploy.sh) | macOS / Linux / Git Bash | Build + deploy backend (EB) and frontend (S3) |
| [deploy.ps1](deploy.ps1) | Windows PowerShell | Same as above, for Windows |
| [cleanup.sh](cleanup.sh) | macOS / Linux / Git Bash | **Delete all** AWS resources (irreversible) |
| [cleanup.ps1](cleanup.ps1) | Windows PowerShell | Same teardown, for Windows |

Use the `.ps1` pair on Windows, the `.sh` pair on macOS/Linux. Don't mix them.

---

## ⚠️ Before you start — two important notes

1. **The scripts do NOT create the database.** `deploy` expects an RDS MySQL
   instance to already exist and asks you for its endpoint. Set up RDS **first**
   using [RDS_SETUP_GUIDE.md](RDS_SETUP_GUIDE.md). (Note: `cleanup` *does* delete
   the RDS instance named `arecanut-mysql-prod`.)

2. **Rotate the committed Cloudinary secret.** [deploy.sh](deploy.sh) and
   [deploy.ps1](deploy.ps1) currently contain a hardcoded `CLOUDINARY_API_SECRET`.
   Anything committed to git is considered leaked — regenerate the secret in the
   [Cloudinary console](https://cloudinary.com/console) and keep the new one out
   of version control (use interactive mode or local-only edits).

---

## Step 1 — Install the required tools

You need **three** CLIs. The scripts check for `aws` but assume `eb` and `npm`
are also present, so install all of them up front.

### AWS CLI
```bash
# macOS
brew install awscli
# Windows (PowerShell, as admin)
winget install -e --id Amazon.AWSCLI
# Any OS with Python
pip install awscli
```

### EB CLI (Elastic Beanstalk) — required by the deploy scripts
```bash
pip install awsebcli
```
Verify: `eb --version`

### Node.js + npm (for building the app)
Install Node.js 18 (matches the EB platform) from https://nodejs.org.
Verify: `node --version` and `npm --version`

### Configure AWS credentials
```bash
aws configure
# Enter: Access Key ID, Secret Access Key, region (ap-south-1), output (json)
```
Verify it works:
```bash
aws sts get-caller-identity
```
The IAM user needs permissions for Elastic Beanstalk, EC2, S3, RDS (describe),
CloudFront, and IAM (instance profiles).

---

## Step 2 — Configure the script

You have two options. **Interactive mode is recommended** because it keeps
secrets out of the file.

### Option A — Interactive (recommended)
Leave `DB_HOST` (and the other secrets) empty in the script. When you run it,
it will prompt you for the values:

```
Enter RDS Database Host: arecanut-mysql-prod.xxxx.ap-south-1.rds.amazonaws.com
Enter Database User: admin
Enter Database Password: ••••••••
Enter JWT Secret (or press Enter to generate one): [auto-generated]
...
```

### Option B — Edit the file
Open [deploy.sh](deploy.sh) or [deploy.ps1](deploy.ps1) and fill in the
`CONFIGURATION` block near the top:

```bash
DB_HOST="arecanut-mysql-prod.xxxx.ap-south-1.rds.amazonaws.com"
DB_USER="admin"
DB_PASSWORD="YourStrongPassword"
JWT_SECRET="<32+ random chars>"
CLOUDINARY_CLOUD_NAME="..."
CLOUDINARY_API_KEY="..."
CLOUDINARY_API_SECRET="..."
```

See [CONFIGURATION_GUIDE.md](CONFIGURATION_GUIDE.md) for where to find each value
and how to generate the JWT secret. If you edit the file, **do not commit it**
with real secrets.

---

## Step 3 — Run the deploy script

Run from the **project root** (the folder containing `server/` and `client/`).

### Windows (PowerShell)
```powershell
powershell -ExecutionPolicy Bypass -File deploy.ps1
```

### macOS / Linux / Git Bash
```bash
bash deploy.sh
```

The script will:
1. Check prerequisites and print your configuration.
2. Ask **"Proceed with deployment? (yes/no)"** — type `yes`.
3. Deploy the backend to Elastic Beanstalk (5–10 min on first run).
4. Seed the admin user over SSH.
5. Build the frontend and upload it to S3.

**Total time: ~15–25 minutes** on first deployment. Re-deploys are faster.

Default admin login created: `admin@arecanut.com` / `adminpassword123` —
**change this password after first login.**

---

## Step 4 — Post-deployment (CloudFront)

The script uploads the frontend to a **private** S3 bucket — it is not publicly
served. To make the site reachable you need a CloudFront distribution in front
of the bucket (with Origin Access Control and a 403/404 → `/index.html` rule for
the React SPA). The script prints this as a TODO at the end.

Once you create the distribution, set `CLOUDFRONT_DIST_ID` in **both** the deploy
and cleanup scripts so future deploys invalidate the cache automatically and
cleanup can disable the distribution.

---

## Re-deploying after code changes

Just run the deploy script again. It detects the existing EB app/environment and
S3 bucket and updates them in place (`eb deploy` + `s3 sync --delete`). It will
not recreate resources that already exist.

> Note on the PowerShell script: [deploy.ps1](deploy.ps1) calls `eb create`
> unconditionally, which errors if the environment already exists. The Bash
> script ([deploy.sh](deploy.sh)) guards this with an existence check. On Windows,
> if you're only pushing new code to an existing environment, you can run
> `cd server; eb deploy` directly instead of the full script.

---

## Step 5 — Tear everything down (cleanup)

When you're done and want to stop all AWS charges:

### Windows (PowerShell)
```powershell
powershell -ExecutionPolicy Bypass -File cleanup.ps1
```

### macOS / Linux / Git Bash
```bash
bash cleanup.sh
```

It asks you to type `yes` to confirm, then deletes, in order:
- EB environment → EB application
- S3 bucket (emptied first)
- RDS database (`arecanut-mysql-prod`, **no final snapshot**)
- Project security groups (`arecanut*`)

**The config block in the cleanup script must match the deploy script** (region,
app/env/bucket names, RDS identifier). If you changed any name in deploy, change
it in cleanup too or resources will be orphaned.

### Manual cleanup the script can't finish
- **CloudFront**: must be *disabled* and wait ~15 min before it can be deleted.
  The script disables it (if `CLOUDFRONT_DIST_ID` is set); you delete it later
  from the console.
- Verify in the console afterward: Elastic Beanstalk, S3, RDS, and
  **Billing → Free Tier** should all show the resources gone / zero usage.

---

## Quick troubleshooting

| Symptom | Fix |
|---------|-----|
| `AWS CLI not found` | Install it (Step 1) and reopen the terminal |
| `eb: command not found` | `pip install awsebcli` |
| `AWS credentials not configured` | Run `aws configure`, verify with `aws sts get-caller-identity` |
| `Please fill in the configuration variables` | Set `DB_HOST`, `DB_USER`, `JWT_SECRET` (or use interactive mode) |
| Database connection error | Check `DB_HOST`/user/password; ensure RDS security group allows MySQL (3306) from EB |
| S3 bucket name taken | Bucket names are globally unique — change `S3_BUCKET_NAME` |
| CORS errors in browser | Set `CORS_ORIGIN` to your real frontend (CloudFront) domain and re-deploy |
| `.ps1` won't run (execution policy) | Use the `-ExecutionPolicy Bypass` form shown above |

For deeper config questions see [CONFIGURATION_GUIDE.md](CONFIGURATION_GUIDE.md).
