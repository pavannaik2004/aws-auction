# IAM Setup Guide for Arecanut Auction Deployment

This guide walks you through creating a dedicated IAM user with the proper permissions for deploying the Arecanut Auction project to AWS.

## Why Create a Dedicated IAM User?

- ✅ **Security Best Practice**: Limit permissions to only what's needed
- ✅ **Isolation**: This project's credentials won't have access to other AWS resources
- ✅ **Easy Cleanup**: You can revoke this user when the project is done
- ✅ **Audit Trail**: AWS can track which actions were done with this user

## Prerequisites

- AWS Account with admin access (to create IAM users)
- AWS Console access

## Step 1: Create IAM User

1. Go to [AWS Console > IAM > Users](https://console.aws.amazon.com/iam/home#/users)
2. Click **Create user**
3. Enter username: `arecanut-deployment`
4. Click **Next** (no need to set password for CLI user)

## Step 2: Attach Policy to User

### Option A: Using the JSON Policy (Recommended)

1. On the user page, click **Add permissions** > **Attach policies directly**
2. Click **Create inline policy** (bottom right)
3. Go to the **JSON** tab
4. Replace the existing JSON with the content from `iam-policy.json` in this repository
5. Click **Next**
6. Name it: `arecanut-deployment-policy`
7. Click **Create policy**

### Option B: Using AWS Managed Policies (Simpler but Broader Permissions)

If you don't want to use the JSON policy, you can attach these AWS-managed policies instead:

1. Click **Add permissions** > **Attach policies directly**
2. Search for and select these policies:
   - `ElasticBeanstalkFullAccess`
   - `AmazonRDSFullAccess`
   - `AmazonS3FullAccess`
   - `CloudFrontFullAccess`
   - `IAMFullAccess`
   - `CloudWatchFullAccess`
   - `AmazonEC2FullAccess`

3. Click **Attach policies**

**Note:** Option B grants broader permissions. Option A is more restrictive and secure.

## Step 3: Generate Access Keys

1. On the user page, go to **Security credentials** tab
2. Scroll down to **Access keys** section
3. Click **Create access key**
4. Choose **Command Line Interface (CLI)**
5. Click **Create access key**
6. You'll see:
   - **Access Key ID** (e.g., `AKIA...`)
   - **Secret Access Key** (e.g., `wJal...`) — **SAVE THIS, you won't see it again**

7. Click **Copy** or **Download .csv file**

**IMPORTANT:** Keep these keys safe! Don't commit them to GitHub or share them.

## Step 4: Configure AWS CLI

Run this command on your computer:

```bash
aws configure
```

When prompted, enter:

```
AWS Access Key ID [None]: AKIA...  # Paste your Access Key ID
AWS Secret Access Key [None]: wJal... # Paste your Secret Access Key
Default region name [None]: us-east-1
Default output format [None]: json
```

This creates `~/.aws/credentials` (Mac/Linux) or `C:\Users\YourUsername\.aws\credentials` (Windows).

## Step 5: Verify Setup

Test that everything works:

```bash
aws sts get-caller-identity
```

You should see output like:

```json
{
    "UserId": "AIDA...",
    "Account": "123456789012",
    "Arn": "arn:aws:iam::123456789012:user/arecanut-deployment"
}
```

If you see an error, double-check your Access Key ID and Secret Access Key.

## Step 6: Deploy!

Now you can run the deployment script:

```bash
# Mac/Linux/Git Bash
bash deploy.sh

# Windows PowerShell
powershell -ExecutionPolicy Bypass -File deploy.ps1
```

The script will use the credentials you just configured.

---

## Cleanup After Project

When you're done with the project:

### Option 1: Deactivate the IAM User (Recommended)

1. Go to [AWS Console > IAM > Users](https://console.aws.amazon.com/iam/home#/users)
2. Click on `arecanut-deployment`
3. Click **Deactivate** (or **Delete user** to remove completely)

This prevents the credentials from being used again but keeps the record.

### Option 2: Delete the IAM User

1. Go to [AWS Console > IAM > Users](https://console.aws.amazon.com/iam/home#/users)
2. Click on `arecanut-deployment`
3. Click **Delete user**
4. Confirm deletion

This removes the user entirely.

---

## Troubleshooting

### "Unable to locate credentials"

Make sure you ran `aws configure` and entered your credentials.

Verify they're stored:
- **Mac/Linux:** `cat ~/.aws/credentials`
- **Windows:** `type C:\Users\YourUsername\.aws\credentials`

### "User: arn:aws:iam::... is not authorized to perform: elasticbeanstalk:..."

The policy wasn't attached correctly. Go back to Step 2 and verify the policy is attached to the user.

### "The user with name arecanut-deployment cannot be found"

The user doesn't exist yet. Go back to Step 1 and create the user first.

### Access Key Error: "The AWS Access Key Id you provided does not exist"

- Double-check you copied the Access Key ID correctly
- The key may have been deactivated or deleted
- Create a new access key in Step 3

---

## Policy Permissions Explained

The `iam-policy.json` includes these permissions:

| Service | Permissions | Why Needed |
|---------|-------------|-----------|
| **Elastic Beanstalk** | Create, update, delete environments & apps | Deploy backend |
| **EC2** | Security groups, VPC management | Network isolation for EB and RDS |
| **RDS** | Create, modify, delete databases | Deploy MySQL database |
| **S3** | Create, manage buckets | Host frontend files |
| **CloudFront** | Create, update distributions | CDN for frontend |
| **IAM** | Create roles for EB | Grant EB instances proper permissions |
| **CloudWatch** | Logs, metrics, alarms | Monitor your app |
| **STS** | Get caller identity | Verify credentials work |

---

## Next Steps

1. ✅ Create IAM user
2. ✅ Attach policy (JSON or AWS-managed)
3. ✅ Generate access keys
4. ✅ Run `aws configure`
5. ✅ Verify with `aws sts get-caller-identity`
6. ✅ Run `bash deploy.sh` or PowerShell equivalent
7. ✅ Done! Your app is now deployed to AWS

For deployment instructions, see [DEPLOYMENT_SCRIPT_README.md](DEPLOYMENT_SCRIPT_README.md).
