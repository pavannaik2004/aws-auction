# Arecanut Auction — Full Deployment Runbook (from scratch)

This is the complete, start-to-finish guide to deploy the app to AWS on a fresh
**Ubuntu** machine (the exam scenario). It covers creating the IAM user and policy,
installing and configuring the AWS CLI, and running the one-command deployment.

**What gets deployed (one script, `aws` CLI only):**

```
        Browser ──HTTPS──►  CloudFront (CDN)
                              │  /api/*  ────────►  EC2 (Node API, :5000)  ──►  RDS MySQL
                              │  everything else ►  S3 (React build)
```

- **RDS MySQL** — database
- **EC2** — runs the Node/Express API (code delivered via a private S3 bundle)
- **S3** — hosts the built React frontend as a static website
- **CloudFront** — one HTTPS domain that serves the app and routes `/api/*` to EC2
  (so there is no CORS / mixed-content problem)

**Region used throughout:** `ap-south-1` (Mumbai). Change it in one place if needed (see Step 6).

---

## Overview of steps

| # | Step | Where | ~Time |
|---|------|-------|-------|
| 1 | Create IAM policy | AWS Console | 3 min |
| 2 | Create IAM user + attach policy | AWS Console | 3 min |
| 3 | Create access keys | AWS Console | 1 min |
| 4 | Install AWS CLI | Ubuntu terminal | 2 min |
| 5 | `aws configure` | Ubuntu terminal | 1 min |
| 6 | Install Node.js, npm, zip, git | Ubuntu terminal | 3 min |
| 7 | Clone the repo | Ubuntu terminal | 1 min |
| 8 | Run `./deploy.sh` | Ubuntu terminal | ~25–30 min |
| 9 | Verify the app | Browser | 2 min |
| 10 | Tear down with `./cleanup.sh` | Ubuntu terminal | ~15 min |

---

## Step 1 — Create the IAM policy

The repo already contains the exact permissions in [`iam-policy.json`](iam-policy.json).
This policy grants the deploy user access to EC2, RDS, S3, CloudFront, IAM, and a few
supporting services.

1. Sign in to the **AWS Console** as your root/admin account.
2. Go to **IAM → Policies → Create policy**.
3. Click the **JSON** tab and paste the contents of `iam-policy.json` (open the file in
   the repo and copy everything).
4. Click **Next**, name it **`arecanut-deployment-policy`**, and **Create policy**.

> Note: this policy is broad (full access to several services) to keep the exam simple.
> For real production you would scope it down.

---

## Step 2 — Create the IAM user and attach the policy

1. Go to **IAM → Users → Create user**.
2. User name: **`arecanut-deployment`**.
3. **Do not** enable console access (this is a programmatic/CLI user).
4. On **Set permissions**, choose **Attach policies directly**, search for
   **`arecanut-deployment-policy`**, tick it, and click **Next → Create user**.

---

## Step 3 — Create access keys

1. Open the **`arecanut-deployment`** user → **Security credentials** tab.
2. Under **Access keys**, click **Create access key**.
3. Choose **Command Line Interface (CLI)**, acknowledge, **Next → Create access key**.
4. **Copy the Access key ID and Secret access key now** (the secret is shown only once).
   Keep them somewhere safe for Step 5.

---

## Step 4 — Install the AWS CLI (Ubuntu)

Open a terminal and run:

```bash
sudo apt-get update
sudo apt-get install -y unzip curl
curl "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "awscliv2.zip"
unzip -o awscliv2.zip
sudo ./aws/install --update
aws --version        # should print aws-cli/2.x ...
```

---

## Step 5 — Configure the AWS CLI

```bash
aws configure
```

Enter the values from Step 3:

```
AWS Access Key ID     : <paste your access key id>
AWS Secret Access Key : <paste your secret access key>
Default region name   : ap-south-1
Default output format  : json
```

Verify it works:

```bash
aws sts get-caller-identity
```

You should see your account number and the `arecanut-deployment` user ARN.

---

## Step 6 — Install Node.js, npm, zip, git

```bash
# Node.js 20 (the app needs Node 18+)
curl -fsSL https://deb.nodesource.com/setup_20.x | sudo -E bash -
sudo apt-get install -y nodejs

# zip (the deploy script bundles the server code) and git
sudo apt-get install -y zip git

node --version   # v20.x
npm --version
zip --version | head -1
```

> If you need a different AWS region, edit the `AWS_REGION="ap-south-1"` line near the
> top of **`deploy.sh`** and **`cleanup.sh`** before running.

---

## Step 7 — Clone the repository

```bash
git clone https://github.com/pavannaik2004/aws-auction.git arecanut-auction
cd arecanut-auction
```

> The deploy script bundles the **local** `server/` folder and builds the **local**
> `client/` folder, so the whole project must be present here. The EC2 server itself
> pulls its code from S3 automatically — you never copy files onto the server.

---

## Step 8 — Deploy

```bash
chmod +x deploy.sh cleanup.sh
./deploy.sh
```

- It prints a plan and asks **`Proceed? (yes/no)`** → type **`yes`**.
- First run takes **~25–30 min** (creating RDS takes ~10 min; CloudFront then propagates
  ~15 min). Re-runs are much faster because it reuses existing resources.
- When it finishes it prints the live URLs, for example:

```
Frontend (CloudFront) : https://xxxxxxxx.cloudfront.net
Frontend (S3 direct)  : http://arecanut-frontend-<account>.s3-website.ap-south-1.amazonaws.com
API health check      : http://<ec2-ip>:5000/
Admin login           : admin@arecanut.com / adminpassword123
```

**What the script does, in order:**
1. **RDS MySQL** — creates the database + a security group, waits until available.
2. **EC2** — zips `server/`, uploads to a private S3 bucket, generates a pre-signed URL,
   launches an instance whose boot script installs Node, downloads the code, writes the
   `.env`, seeds the admin user, and starts the API with `pm2`.
3. **S3** — creates the frontend bucket and configures it as a static website.
4. **CloudFront** — creates the CDN with two origins (S3 default, EC2 for `/api/*`).
5. **Frontend build** — builds React with `VITE_API_URL` set to the CloudFront URL and
   uploads it to S3.

---

## Step 9 — Verify

- **API is up** (available ~2–3 min after EC2 launch):
  ```bash
  curl http://<ec2-ip>:5000/
  # -> Arecanut Auction API is running...
  ```
- **Full app** (once CloudFront finishes deploying, ~15 min): open the
  **CloudFront URL** in a browser.
- **Log in** with `admin@arecanut.com` / `adminpassword123`.
- **Prove the whole chain from the terminal** (frontend → CloudFront → EC2 → RDS):
  ```bash
  curl -X POST https://<cloudfront-domain>/api/auth/login \
    -H "Content-Type: application/json" \
    -d '{"email":"admin@arecanut.com","password":"adminpassword123"}'
  # -> returns a JWT token + user object if everything is wired correctly
  ```

### Default credentials

| Purpose | Username | Password |
|---------|----------|----------|
| App admin login | `admin@arecanut.com` | `adminpassword123` |
| RDS MySQL master | `arecanutadmin` | `adminadmin` |

> Change the admin password after first login for a real deployment.

---

## Step 10 — Tear everything down (stop billing)

When you are done, delete all AWS resources:

```bash
./cleanup.sh
```

Type **`yes`** when prompted. It deletes CloudFront, EC2, RDS, both S3 buckets, and the
security groups. RDS deletion and CloudFront disable each take several minutes, so the
whole teardown is ~15 min. If a security group reports "still in use," re-run
`./cleanup.sh` a few minutes later.

Finally, confirm in the console (**RDS**, **EC2**, **CloudFront**, **S3**) that everything
is gone and check **Billing → Free Tier**.

---

## Troubleshooting

| Symptom | Fix |
|---------|-----|
| `AWS credentials not configured` | Re-run `aws configure` (Step 5); check `aws sts get-caller-identity`. |
| `'zip' not found` | `sudo apt-get install -y zip`. |
| `Could not resolve an AL2023 AMI` | Check your region is correct and the CLI is configured. |
| API URL returns nothing for a few minutes | Normal — EC2 needs ~2–3 min to finish `npm install` and start `pm2`. |
| CloudFront URL shows an error right after deploy | Normal — CloudFront takes ~15 min to propagate. Use the S3-direct URL or the EC2 IP meanwhile. |
| Login fails | Ensure RDS finished creating and the EC2 boot script ran; re-run `./deploy.sh` (idempotent) to rebuild/redeploy. |
| Access denied on an AWS call | The IAM policy may not be attached — recheck Step 2. |
| Vite build error: `Cannot find module @rollup/rollup-linux-x64-gnu` | Known npm optional-dependency bug from a cross-platform `package-lock.json`. The deploy script already removes `client/node_modules` + `package-lock.json` before installing, so it is handled automatically. If you ever build the client by hand, run `rm -rf node_modules package-lock.json && npm install` first. |

## Notes / caveats

- The database and API security groups are open to `0.0.0.0/0` for demo simplicity.
- Secrets (DB password, JWT, Cloudinary keys) are written to the EC2 `.env` in plaintext.
- The Cloudinary API keys are currently hardcoded in `deploy.sh`/`deploy.ps1` — rotate them
  for anything beyond a demo.
- On **Windows** instead of Ubuntu, use the PowerShell twins: `pwsh -File .\deploy.ps1`
  and `pwsh -File .\cleanup.ps1` (they use `npm.cmd` and `Compress-Archive` instead of
  `npm`/`zip`, but do exactly the same thing).

---

## Appendix — Rehearse on Windows with WSL (recommended before the exam)

You can practise the exact Ubuntu flow on your Windows machine using WSL. This whole
deployment was validated end-to-end this way.

1. Install Ubuntu (no interactive user prompt) and open it as root:
   ```powershell
   wsl --install -d Ubuntu --no-launch
   wsl -d Ubuntu -u root
   ```
2. Inside Ubuntu, install the tools (same as Steps 4 & 6):
   ```bash
   apt-get update -y
   apt-get install -y zip unzip curl git ca-certificates nodejs npm
   cd /tmp && curl -sSL "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o awscliv2.zip \
     && unzip -oq awscliv2.zip && ./aws/install --update
   ```
3. Reuse your **Windows** AWS credentials instead of re-running `aws configure`
   (replace `<you>` with your Windows username):
   ```bash
   mkdir -p ~/.aws
   cp /mnt/c/Users/<you>/.aws/credentials ~/.aws/credentials
   cp /mnt/c/Users/<you>/.aws/config      ~/.aws/config
   aws sts get-caller-identity        # confirm it works
   ```
4. Clone and run exactly as in Steps 7–8:
   ```bash
   cd ~ && git clone https://github.com/pavannaik2004/aws-auction.git arecanut && cd arecanut
   chmod +x deploy.sh cleanup.sh
   ./deploy.sh          # type: yes
   # ... verify ...
   ./cleanup.sh         # type: yes  (always tear down to stop billing)
   ```
