# RDS MySQL Setup Guide for Arecanut Auction

This guide walks you through creating an RDS MySQL database for your application.

---

## 📋 Quick Summary

You'll create:
- **Database Engine:** MySQL
- **Instance Class:** db.t3.micro (Free Tier)
- **Storage:** 20 GB (Free Tier)
- **Single-AZ:** Yes (Free Tier)
- **Region:** ap-south-1 (Mumbai)

**Time needed:** 10-15 minutes

---

## Step-by-Step Instructions

### **Step 1: Open AWS Console**

1. Go to [AWS Console](https://console.aws.amazon.com/)
2. Sign in with your AWS account
3. Search for **RDS** in the search bar at the top
4. Click on **RDS** (Relational Database Service)

---

### **Step 2: Create Database**

1. In the RDS Dashboard, click **Create database** (orange button)
2. You'll see the database creation page

---

### **Step 3: Choose Database Engine**

**Standard Create** should already be selected.

Under "Engine options":
- Click on **MySQL** 
- Choose version **8.0.35** or latest **8.0.x** version (not 5.7)

```
✓ MySQL
  Version: MySQL 8.0.35 (or latest 8.0.x)
```

---

### **Step 4: Choose Templates**

Select **Free tier** template to automatically optimize settings for AWS Free Tier.

```
Choose a template:
  ◉ Free tier
  ○ Dev/Test
  ○ Production
```

This will:
- ✅ Auto-select `db.t3.micro` instance
- ✅ Set 20 GB storage
- ✅ Enable Single-AZ (no Multi-AZ cost)
- ✅ Disable automated backups to save costs

---

### **Step 5: DB Instance Identifier**

Under "Settings" section:

**DB instance identifier:** Enter a name for your database instance

```
DB instance identifier: arecanut-mysql-prod
```

This is the **internal name AWS uses**, not the database name. Keep it simple.

---

### **Step 6: Master Username and Password**

**Master username:**
```
Master username: admin
```

**Master user password:**
```
Master user password: YourStrongPassword123!
```

⚠️ **IMPORTANT:** 
- Use a **STRONG password** (mix of uppercase, lowercase, numbers, symbols)
- **Save this password** somewhere safe (you'll need it for the deployment script)
- Example: `Arecanut@2024#Secure`

**Confirm password:** Re-enter the same password

---

### **Step 7: DB Instance Class**

Under "DB instance class":

```
✓ Burstable classes (includes t classes)
  Instance type: db.t3.micro
```

✅ Should already be selected if you chose "Free tier" template.

---

### **Step 8: Storage**

Under "Storage":

```
Storage type: General Purpose (SSD)
Allocated storage: 20 GB
Storage autoscaling: ☐ (uncheck if checked)
```

For a demo project, disable autoscaling to avoid unexpected charges.

---

### **Step 9: Connectivity**

Under "Connectivity":

**VPC:** 
```
VPC: Default VPC
```

**DB Subnet Group:**
```
Create new DB Subnet Group: default
```

**Public accessibility:**
```
☐ Yes  (leave unchecked)
☐ No   (checked - best for security)
```

Keep it private - your EB instance will connect via internal network.

**VPC Security Group (firewall):**
```
○ Choose existing
✓ Create new

Security group name: arecanut-rds-sg
```

This creates a firewall rule for your database.

---

### **Step 10: Database Authentication**

Under "Database authentication":

```
✓ Password authentication
```

This is the standard method.

---

### **Step 11: Monitoring and Backups**

Under "Backup":

```
Backup retention period: 1 day (or 0 for Free Tier)
Preferred backup window: No preference
```

Under "Monitoring":

```
☐ Enable Enhanced monitoring (leave unchecked - costs money)
```

Under "Deletion protection":

```
☐ Enable deletion protection (optional - prevents accidental deletion)
```

---

### **Step 12: Additional Configuration**

Click **Additional configuration** to expand:

**Database name:**
```
Initial database name: arecanut_auction
```

This creates the default database automatically.

**DB Parameter Group:**
```
default.mysql8.0
```

Leave as default.

**DB Option Group:**
```
default:mysql-8-0
```

Leave as default.

**Backup retention period:**
```
1 day (or 0 for Free Tier)
```

**Deletion protection:**
```
☐ (unchecked for Free Tier demo)
```

---

### **Step 13: Review and Create**

Scroll down and review all settings:

```
✓ Engine: MySQL 8.0.35
✓ DB instance class: db.t3.micro
✓ Storage: 20 GB
✓ Single-AZ: Yes
✓ VPC: Default
✓ Security Group: arecanut-rds-sg
✓ Database name: arecanut_auction
✓ Master user: admin
```

Click **Create database** (orange button at bottom right)

---

### **Step 14: Wait for Creation**

A message appears: "Database is being created..."

This takes **5-10 minutes**. Don't refresh the page, just wait.

You'll see:
```
Status: Creating ● arecanut-mysql-prod

Approx time to create: ~10 minutes
```

---

### **Step 15: Database Created! Copy the Endpoint**

When status changes to **Available**:

1. Click on `arecanut-mysql-prod` to open the database details
2. Scroll down to find **Connectivity & security** section
3. Look for **Endpoint & port**:

```
Endpoint: arecanut-mysql-prod.c1234567.ap-south-1.rds.amazonaws.com
Port: 3306
```

⚠️ **COPY THIS ENDPOINT** - you need it for the deployment script!

**Save this information:**
```
DB_HOST = arecanut-mysql-prod.c1234567.ap-south-1.rds.amazonaws.com
DB_PORT = 3306
DB_USER = admin
DB_PASSWORD = YourStrongPassword123!
DB_NAME = arecanut_auction
```

---

## 🔒 Configure Security Group (Allow EB to Connect)

Your database is created but the security group (firewall) doesn't allow EB to connect yet.

### **Step 1: Find Security Group**

1. In RDS dashboard, click **Connectivity & security** tab
2. Under **Security groups**, click on `arecanut-rds-sg`
3. This opens EC2 Security Groups page

### **Step 2: Add Inbound Rule**

1. Click on the `arecanut-rds-sg` security group
2. Go to **Inbound rules** tab
3. Click **Edit inbound rules**
4. Click **Add rule**

### **Step 3: Configure MySQL Rule**

```
Type: MySQL/Aurora
Protocol: TCP
Port range: 3306
Source: (leave empty for now)
```

**After EB is created**, you'll come back and set:
```
Source: sg-xxxxx (EB security group ID)
```

For now, you can set:
```
Source: 0.0.0.0/0 (anywhere - less secure but works for testing)
```

Or leave it and add the rule after EB is created.

---

## ✅ Verification Checklist

Before moving to deployment:

- [ ] RDS database status shows **Available** (green)
- [ ] Database name: `arecanut_auction`
- [ ] Engine: MySQL 8.0.35
- [ ] Instance class: db.t3.micro
- [ ] Storage: 20 GB
- [ ] Endpoint copied: `arecanut-mysql-prod.c1234567.ap-south-1.rds.amazonaws.com`
- [ ] Master username: `admin`
- [ ] Master password saved securely
- [ ] Security group created: `arecanut-rds-sg`
- [ ] Inbound rule added for MySQL 3306

---

## 📝 Fill in Deployment Script

Once you have all the details, update your `deploy.sh`:

```bash
# Open deploy.sh and find the configuration section:

DB_HOST="arecanut-mysql-prod.c1234567.ap-south-1.rds.amazonaws.com"
DB_PORT="3306"
DB_NAME="arecanut_auction"
DB_USER="admin"
DB_PASSWORD="YourStrongPassword123!"
```

---

## 🧪 Optional: Test Connection Locally

If you have MySQL client installed locally, you can test:

```bash
mysql -h "arecanut-mysql-prod.c1234567.ap-south-1.rds.amazonaws.com" \
      -u admin \
      -p

# When prompted for password, enter: YourStrongPassword123!
```

You should see:
```
mysql>
```

Type `quit` to exit.

If you don't have MySQL client, don't worry - the deployment script will test it.

---

## ⚠️ Common Issues

### **"Can't connect to MySQL server"**
- Check if RDS status is **Available**
- Wait a few more minutes if just created
- Verify endpoint is correct
- Check security group allows MySQL 3306

### **"Access denied for user 'admin'"**
- Verify password is correct
- Check no typos in username or password
- Verify you're using the right endpoint

### **"RDS instance in wrong region"**
- Make sure you're creating in **ap-south-1** (Mumbai)
- Go to AWS Console top-right, change region if needed

### **"Too many RDS instances"**
- Check you don't have multiple RDS instances running
- Delete old/test instances to avoid costs

---

## 💰 Cost Breakdown

**Free Tier Eligibility (12 months):**
- ✅ db.t3.micro instance: Free
- ✅ 20 GB storage: Free
- ✅ Data transfer: Free (within region)
- ✅ Single-AZ: Free

**What costs money (avoid):**
- ❌ db.t3.small or larger: Not free
- ❌ Multi-AZ: ~1.5x cost
- ❌ Read replicas: Extra cost
- ❌ Enhanced monitoring: Extra cost
- ❌ Automated backups beyond 7 days: Extra cost

**Estimated monthly cost if no Free Tier:** $15-20 USD

---

## Next Steps

1. ✅ Create RDS database (this guide)
2. ✅ Copy endpoint & credentials
3. ✅ Configure security group
4. ✅ Update deployment script with DB details
5. ✅ Run deployment script (`bash deploy.sh`)

---

## Troubleshooting Checklist

Before contacting support:

- [ ] RDS endpoint is reachable (copy full endpoint correctly)
- [ ] Database is in **ap-south-1** region
- [ ] Database status is **Available** (not "creating")
- [ ] Security group allows MySQL 3306 inbound
- [ ] Username is `admin` (not `Admin` or `ADMIN`)
- [ ] Password doesn't have special characters that need escaping
- [ ] You're using correct endpoint (not the reader endpoint if it shows one)

---

**You're now ready to deploy the application!** 🚀
