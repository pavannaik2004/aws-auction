# Configuration Guide for Arecanut Auction Deployment

This guide shows you exactly what values to fill in the deployment scripts before running them.

## Quick Setup Checklist

- [ ] Get your Cloudinary credentials from https://cloudinary.com/console
- [ ] Have your RDS database endpoint ready
- [ ] Generate a JWT secret
- [ ] Update configuration in `deploy.sh` or `deploy.ps1`
- [ ] Run the deployment script

---

## Configuration Values Explained

### **AWS Region**
```
AWS_REGION="ap-south-1"  # India (Mumbai) - Already set
```
✅ Already configured in the scripts

### **Database Configuration**

You need these values from your RDS instance:

```bash
DB_HOST="arecanut-mysql-prod.c1234567.ap-south-1.rds.amazonaws.com"
DB_PORT="3306"
DB_NAME="arecanut_auction"
DB_USER="admin"
DB_PASSWORD="YourStrongPassword123!"
```

**Where to find these:**
1. Go to **AWS Console > RDS > Databases > arecanut-mysql-prod**
2. Copy the **Endpoint** → this is your `DB_HOST`
3. Default port is `3306`
4. Use the username/password you created when setting up RDS

### **JWT Secret**

Generate a strong random string for security:

**On Mac/Linux:**
```bash
openssl rand -base64 32
```

**On Windows PowerShell:**
```powershell
$secret = -join ((65..90) + (97..122) + (48..57) | Get-Random -Count 32 | ForEach-Object {[char]$_})
Write-Host $secret
```

**Or just use an online generator:** https://randomkeygen.com/

Example output:
```
JWT_SECRET="aB1xYz9wQ3pL7mK2nJ5vH8tG6rF4dC0sE"
```

### **Cloudinary Configuration**

Get these from https://cloudinary.com/console:

```bash
CLOUDINARY_CLOUD_NAME="your-cloud-name"      # e.g., "dv6dcmld"
CLOUDINARY_API_KEY="1234567890123456"        # e.g., "123456789012345"
CLOUDINARY_API_SECRET="abcdefghijklmnopqrst" # e.g., "abc-123-def"
```

**How to find them:**
1. Log in to [https://cloudinary.com/console](https://cloudinary.com/console)
2. At the top, you'll see **Cloud name** → Copy this
3. Scroll down to **API Keys**
4. Copy your **API Key** and **API Secret**

⚠️ **Important:** Never share your API Secret publicly!

---

## How to Update the Scripts

### **For Bash (deploy.sh / cleanup.sh):**

Edit the file with your values:

```bash
# Near the top of deploy.sh, find this section:
AWS_REGION="ap-south-1"  # ✅ Already set
DB_HOST="your-rds-endpoint.ap-south-1.rds.amazonaws.com"
DB_PORT="3306"
DB_NAME="arecanut_auction"
DB_USER="admin"
DB_PASSWORD="your-password"
JWT_SECRET="your-jwt-secret"
CLOUDINARY_CLOUD_NAME="your-cloud-name"
CLOUDINARY_API_KEY="your-api-key"
CLOUDINARY_API_SECRET="your-api-secret"
```

Then save and run:
```bash
bash deploy.sh
```

### **For PowerShell (deploy.ps1 / cleanup.ps1):**

Edit the file with your values:

```powershell
# Near the top of deploy.ps1, find this section:
$AWS_REGION = "ap-south-1"  # ✅ Already set
$DB_HOST = "your-rds-endpoint.ap-south-1.rds.amazonaws.com"
$DB_PORT = "3306"
$DB_NAME = "arecanut_auction"
$DB_USER = "admin"
$DB_PASSWORD = "your-password"
$JWT_SECRET = "your-jwt-secret"
$CLOUDINARY_CLOUD_NAME = "your-cloud-name"
$CLOUDINARY_API_KEY = "your-api-key"
$CLOUDINARY_API_SECRET = "your-api-secret"
```

Then save and run:
```powershell
powershell -ExecutionPolicy Bypass -File deploy.ps1
```

---

## Example Configuration (Filled In)

Here's what it might look like after filling in real values:

```bash
AWS_REGION="ap-south-1"
EB_APP_NAME="arecanut-auction"
EB_ENV_NAME="arecanut-api-prod"
S3_BUCKET_NAME="arecanut-frontend-prod"

DB_HOST="arecanut-mysql-prod.c5x3z7q8.ap-south-1.rds.amazonaws.com"
DB_PORT="3306"
DB_NAME="arecanut_auction"
DB_USER="admin"
DB_PASSWORD="MyP@ssw0rd123!"
JWT_SECRET="aB1xYz9wQ3pL7mK2nJ5vH8tG6rF4dC0sE"

CLOUDINARY_CLOUD_NAME="dv6dcmld"
CLOUDINARY_API_KEY="123456789012345"
CLOUDINARY_API_SECRET="abc-123-def-456-ghi"
```

---

## Interactive Mode (No Pre-Configuration Needed)

If you leave the values blank in the script, it will ask you interactively:

```bash
$ bash deploy.sh

Some configuration variables are empty. Please provide them:

Enter RDS Database Host: arecanut-mysql-prod.c5x3z7q8.ap-south-1.rds.amazonaws.com
Enter Database User: admin
Enter Database Password: ••••••••
Enter JWT Secret (or press Enter to generate one): [auto-generated]
Enter Cloudinary Cloud Name (optional): dv6dcmld
Enter Cloudinary API Key (optional): 123456789012345
Enter Cloudinary API Secret (optional): abc-123-def-456-ghi
Enter CORS Origin (or leave empty for now): 

Proceed with deployment? (yes/no): yes
```

This is the easiest option if you don't want to edit the script files.

---

## Troubleshooting

### "Database connection error"
- Verify `DB_HOST` is correct (check RDS console)
- Verify `DB_USER` and `DB_PASSWORD` are correct
- Verify RDS security group allows MySQL from EB

### "Cloudinary upload fails"
- Double-check `CLOUDINARY_CLOUD_NAME`, `CLOUDINARY_API_KEY`, `CLOUDINARY_API_SECRET`
- Regenerate API keys in Cloudinary console if needed
- Make sure you're using the API Secret, not API Key in the wrong field

### "CORS errors in browser"
- This is set automatically by the script using your frontend domain
- If issues persist, check that `CORS_ORIGIN` matches your CloudFront domain

---

## Region Reference

All scripts are now set to **ap-south-1 (Mumbai, India)**. If you need to change regions:

| Region | Code | Location |
|--------|------|----------|
| Mumbai | `ap-south-1` | India (Current) |
| Singapore | `ap-southeast-1` | Southeast Asia |
| Tokyo | `ap-northeast-1` | Japan |
| Virginia | `us-east-1` | USA East |
| Ireland | `eu-west-1` | Europe |

To change region, update:
1. `deploy.sh`: `AWS_REGION="new-region"`
2. `deploy.ps1`: `$AWS_REGION = "new-region"`
3. `cleanup.sh`: `AWS_REGION="new-region"`
4. `cleanup.ps1`: `$AWS_REGION = "new-region"`

---

## Next Steps

1. ✅ Gather all configuration values (DB, JWT, Cloudinary)
2. ✅ Update the deployment script
3. ✅ Make sure IAM user has proper permissions
4. ✅ Run `bash deploy.sh` (Bash) or PowerShell equivalent
5. ✅ Monitor deployment progress
6. ✅ Verify everything works
7. ✅ Run `bash cleanup.sh` when done to delete all resources

---

**Ready to deploy?** Just update the configuration and run the script!
