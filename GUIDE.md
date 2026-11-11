---
title: "SATC AWS Implementation Guide"
subtitle: "Click-by-click deployment, screenshot checklist, testing and teardown"
author: "Petrus-Louw van Rhyn"
---

# How this works

Everything is built with CloudFormation templates (the `infra/` folder). You run them from **AWS CloudShell**, a terminal inside the AWS console, so you don't need anything installed on your PC except JMeter on Thursday. Your job is to deploy, take screenshots, and understand what each piece does.

| When | What | Time |
|---|---|---|
| Tue night | Part 1 Account setup · Part 2 Deploy core stacks (mostly waiting) | 1.5 h |
| Wed | Part 3 Post-deploy · Part 4 Screenshots (Deliverable 3A) · Part 5 IaC evidence · Part 6 CI/CD | 5–6 h |
| Thu | Part 7 Testing (functional, security, auto scaling, JMeter) · cost estimate | 4–5 h |
| Fri | Part 8 Blue/green demo · assemble Word evidence · Part 9 Teardown | 3 h |

> **Golden rules**
> 1. Everything is in **Europe (Stockholm) eu-north-1**. Console URLs should start with `eu-north-1.console.aws.amazon.com`.
> 2. Screenshot **with the browser address bar visible**. It proves the screenshot is from your account. Use Win+Shift+S.
> 3. If anything goes red (`CREATE_FAILED`): CloudFormation → the stack → **Events** tab → screenshot the **first** red row → send it to Claude.

# Part 1 — Account setup (tonight)

Your account was created with AWS's **new AWS experience** (Free plan, no card). It is locked to **Europe (Stockholm) eu-north-1**, so there is no region selector. That's expected. Everything in this project runs in eu-north-1.

> **Two platform limitations to note in your evidence document** (and mention if questioned):
> 1. AWS WAF can't be attached to CloudFront on this account type, so the WAF is attached to the **Application Load Balancer and the API Gateway stage**. All dynamic traffic (`/app/*`, `/api/*`) still passes through it.
> 2. Amazon Inspector isn't offered on this account type. The vulnerability scan uses **Systems Manager Patch Manager** instead (Part 7.3).

## 1.1 Secure your sign-in with MFA
Click your account name (top right) and look for **Security credentials**. If it's there: **Assign MFA device** → name `root-phone` → **Authenticator app** → scan → two codes → **Add MFA**.
If you sign in with an **AWS Builder ID** instead, go to **profile.aws.amazon.com** → **Security** → **Multi-factor authentication (MFA)** → **Register device** → Authenticator app.
📸 *Screenshot 1.1: MFA device registered*

## 1.2 Budgets
Search bar → **Budgets** → **Create budget**:
1. **Use a template** → **Zero spend budget** → your email → **Create budget**.
2. **Create budget** → **Use a template** → **Monthly cost budget** → name `SATC-monthly-150` → amount `150` → your email → **Create budget**.

📸 *Screenshot 1.2: the Budgets list with both budgets* (evidence for Deliverable 5A.2)

## 1.3 (Optional) Admin IAM user
Search **IAM** → **Users** → **Create user**. If this works on your account: name `pl-admin` → **Provide console access** → **I want to create an IAM user** → custom password → **Next** → **Attach policies directly** → **AdministratorAccess** → **Create user** → open the user → **Security credentials** → **Assign MFA device**. After the security stack is deployed, add `pl-admin` to the group `satc-administrators`, which enforces MFA. If IAM user creation is blocked, skip this step. The `satc-administrators` group and its policy are still evidence of "MFA for privileged operations".

## 1.4 Note your public IP
Open **checkip.amazonaws.com**, write the number down (e.g. `102.65.12.34`). It goes into the SSH rule of the app security group.

# Part 2 — Deploy the core stacks (tonight, ~60 min, mostly waiting)

## 2.1 Open CloudShell and upload the project
1. Console top bar → the **>_** icon (CloudShell), next to the bell. Wait for the prompt.
2. CloudShell → **Actions** (top right) → **Upload file** → choose `satc-platform.zip`.
3. Type:
```bash
aws configure get region          # must print eu-north-1
unzip -q satc-platform.zip && cd satc-platform && chmod +x tools/*.sh scripts/*.sh
ls
```

## 2.2 Deploy, one stack at a time
Run each line and wait for `==> ... complete` before the next one. The first run asks a few questions: your IP, your email, the GitHub repo (`VanRhynE/satc-platform`), and **true** for the next three.

```bash
./tools/deploy.sh network      # ~3 min   VPC, subnets, NAT, routes, NACLs, SGs, flow logs
./tools/deploy.sh security     # ~3 min   KMS, IAM roles, CloudTrail, Config, WAF (regional)
./tools/deploy.sh data         # 25-45 min  RDS Multi-AZ + read replica, DynamoDB, S3
./tools/deploy.sh cache        # ~10 min  ElastiCache Redis
./tools/deploy.sh app          # ~10 min  ALB, Auto Scaling, CloudFront, Cognito, API GW, Lambda
./tools/deploy.sh monitoring   # ~1 min   alarms, dashboard, saved queries, X-Ray group
```

> **CloudShell may time out** while the database builds (about 20 minutes with no typing). The stack **keeps building in AWS**. Open **CloudFormation → Stacks** in another tab and watch `satc-data`. When it shows `CREATE_COMPLETE`, reopen CloudShell, `cd satc-platform`, and continue with `./tools/deploy.sh cache`.

> **If the Free plan rejects something.** For example, the `satc-data` events might say Multi-AZ, read replicas or 35-day backups aren't allowed on your plan. Then:
> ```bash
> aws cloudformation delete-stack --stack-name satc-data && aws cloudformation wait stack-delete-complete --stack-name satc-data
> nano tools/config.env      # set MULTI_AZ=false and/or READ_REPLICA=false, Ctrl+O Enter Ctrl+X
> ./tools/deploy.sh data
> ```
> Take a screenshot of the error first. A documented constraint plus a workaround is good evidence. The same applies to `USE_CACHE=false` if ElastiCache is refused.

## 2.3 After deployment
1. Check your email → **AWS Notification – Subscription Confirmation** → **Confirm subscription**. Without this you get no alarm emails.
2. (If you created `pl-admin` in 1.3) IAM → **User groups** → `satc-administrators` → **Add users** → `pl-admin`. This group denies everything unless you signed in with MFA, which covers the brief's "MFA for privileged operations".
3. (Optional, Origin Shield for the brief's caching section) `ORIGIN_SHIELD=true ./tools/deploy.sh app`. If the account refuses it, the update rolls back by itself and nothing breaks. Screenshot the error as evidence of the platform limitation.

# Part 3 — Post-deploy (Wednesday morning)

```bash
cd ~/satc-platform
./tools/post-deploy.sh
```
This seeds 12 products into DynamoDB, uploads the website to S3, and creates a Cognito test user. Then open the **Website** URL it prints (`https://dxxxx.cloudfront.net`). The three status pills should go green, and the product grid should load. Click **Order 1 (demo)** on a product and watch the log panel show `201`.

📸 *Screenshot 3: the live website* (use this on your presentation's title or architecture slide)

> If the products show "Could not load", wait 5 minutes. The EC2 instances install Node.js on first boot. Then check **EC2 → Target groups → satc-app-tg → Targets**: both should be *healthy*.

# Part 4 — Screenshot checklist: Deliverable 3A (18 marks)

Paste each screenshot into the evidence Word document under the matching heading. 📸 = must have.

## 4.1 Compute (3 marks)
- 📸 **EC2 → Instances**: three running instances (2 × `satc-app`, 1 × `satc-staging`), type t3.micro, in two different AZs.
- 📸 Click an instance → **Details** tab: AMI ID and AMI name (`al2023-ami-...`). *AMI selection*: Amazon Linux 2023, resolved from AWS's public SSM parameter, so every launch uses the latest patched image. Free plan eligible, long-term support, and comes with the SSM agent.
- 📸 **EC2 → Launch templates → satc-app-lt → Details**, then the **Advanced details** section showing the user data.
- 📸 **EC2 → Auto Scaling groups → satc-app-asg**: **Details** (min 2 / desired 2 / max 4), then the **Automatic scaling** tab (CPU 70% and RequestCountPerTarget 1000 target-tracking policies), and **Instance management**.
- 📸 **EC2 → Target groups → satc-app-tg → Targets** (healthy) and **Health checks** (`/app/health`).
- 📸 **EC2 → Load balancers → satc-alb → Listeners and rules** → click the rule: the default action is 403, and rule 1 forwards only when the `X-Origin-Verify` header matches.
- 📸 **Lambda → Functions → satc-order-api → Configuration → Environment variables**, then **VPC**, then **Monitoring and operations tools** (X-Ray active).

## 4.2 Storage (3 marks)
- 📸 **S3 → Buckets**: the `satc-` buckets.
- 📸 `satc-site-…` → **Properties**: Bucket Versioning *Enabled*, Default encryption *SSE-KMS*.
- 📸 `satc-site-…` → **Permissions**: Block public access *On*, plus the Bucket policy that allows only the CloudFront distribution.
- 📸 `satc-media-…` → **Management** → Lifecycle rule (Standard-IA after 30 days → Glacier after 90).
- 📸 **EC2 → Elastic Block Store → Volumes**: gp3, 20 GiB, **3000 IOPS**, **125 MiB/s**, Encrypted *Yes*.
- 📸 **CloudFront → Distributions → your distribution → Origins** tab (S3 with OAC, ALB, API Gateway), then the **Behaviors** tab.

## 4.3 Database (3 marks)
- 📸 **RDS → Databases**: `satc-postgres` (Primary) and `satc-postgres-replica` (Replica).
- 📸 `satc-postgres` → **Configuration**: Multi-AZ *Yes*, and the **Connectivity & security** section showing the secondary zone.
- 📸 → **Maintenance & backups**: automated backups *Enabled*, retention **35 days**.
- 📸 → **Connectivity & security**: Publicly accessible *No*, security group `satc-sg-db`.
- 📸 **Schema and indexes**: EC2 → Instances → select `satc-staging` → **Connect** → **Session Manager** → **Connect**, then paste:
```bash
sudo -i
source /etc/satc/app.env
export PGPASSWORD=$(aws secretsmanager get-secret-value --region "$AWS_REGION" --secret-id "$DB_SECRET_ARN" --query SecretString --output text | python3 -c 'import sys,json;print(json.load(sys.stdin)["password"])')
psql "host=$DB_HOST dbname=satc user=satcadmin sslmode=require" -c '\dt' -c '\di' -c 'SELECT * FROM centres;' -c 'SELECT order_id,status,subtotal,created_at FROM orders LIMIT 5;'
```
- 📸 **DynamoDB → Tables → satc-inventory → Explore table items**, then **Backups** (PITR on) and **Additional settings** (encryption: customer managed KMS key).
- 📸 **ElastiCache → Redis OSS caches → satc-redis**: encryption in transit and at rest *Enabled*.
- 📸 **Secrets Manager → Secrets**: `satc/rds/master` (generated password, KMS-encrypted, never stored in the template).

## 4.4 Networking (3 marks)
- 📸 **VPC → Your VPCs → satc-vpc → Resource map** tab. This is the best single network screenshot.
- 📸 **VPC → Subnets**, filtered to `satc`: six subnets with their CIDRs and AZs.
- 📸 **VPC → Route tables**: for each `satc-*-rt`, the **Routes** tab and the **Subnet associations** tab (public → igw; app → nat + endpoints; data → local only).
- 📸 **VPC → NAT gateways** (Available, in public-a) and **Internet gateways** (Attached).
- 📸 **VPC → Security groups**: the **Inbound rules** for each of `satc-sg-alb`, `-app`, `-db`, `-cache`.
- 📸 **VPC → Network ACLs** → `satc-data-nacl` → Inbound and Outbound rules.
- 📸 **VPC → Endpoints**: the S3 and DynamoDB gateway endpoints.

## 4.5 Security & compliance (3 marks)
- 📸 **IAM → Roles → satc-EC2Role → Permissions**. Expand the inline policy. Repeat for `satc-LambdaRole` and `satc-RDSRole`.
- 📸 **IAM → User groups → satc-administrators → Permissions → deny-all-without-mfa**.
- 📸 **KMS → Customer managed keys → satc-data → Key policy**, then the **Key rotation** tab (enabled).
- 📸 **WAF & Shield → Web ACLs** (region Europe (Stockholm)) → `satc-waf` → **Rules** tab (5 rules), then **Associated AWS resources**, which should list the ALB `satc-alb` and the API stage `satc-api/prod`.
- 📸 **CloudTrail → Trails → satc-audit-trail** (logging on, log file validation *Enabled*, SSE-KMS).
- 📸 **Config → Rules**: the compliance column. If anything is non-compliant, screenshot it and write one line on why. For example, `iam-user-mfa-enabled` should be compliant because you added MFA.

## 4.6 Monitoring & logging (3 marks)
- 📸 **CloudWatch → Dashboards → satc-operations**. Take this after browsing the site for a few minutes so the graphs have data.
- 📸 **CloudWatch → Alarms → All alarms**: the 11 `satc-` alarms, plus the scaling alarms (TargetTracking-…).
- 📸 **CloudWatch → Metrics → All metrics**: the custom namespaces **SATC/App**, **SATC/Orders** and **CWAgent** (memory and disk).
- 📸 **CloudWatch → Log groups → /satc/vpc-flow-logs** → open a stream.
- 📸 **CloudWatch → Logs Insights → Queries** (right-hand panel) → **Saved queries → SATC/Slowest app requests** → **Run query**.
- 📸 **CloudWatch → X-Ray traces → Trace map** (after a few `/api/` calls), then **Traces** → open one.

# Part 5 — Infrastructure as Code evidence (Deliverable 3B, 6 marks)
- 📸 **CloudFormation → Stacks**: all stacks `CREATE_COMPLETE`.
- 📸 For `satc-network`: the **Parameters**, **Outputs**, **Resources** and **Template** tabs.
- 📸 `satc-app` → **Template** tab → **View in Infrastructure Composer** (or Application Composer). The visual canvas screenshot is excellent for both the evidence and the presentation.
- 📸 GitHub repo → the `infra/` folder (after Part 6).
- In the Word document, explain parameters (e.g. `AdminCidr`, `MultiAZ`), outputs/exports (cross-stack references), and the benefits: reproducibility, version control, disaster recovery (rebuild the whole region with 7 commands).

# Part 6 — CI/CD pipeline (Deliverable 3C, 6 marks)

## 6.1 Create the GitHub repository and token
1. **github.com/new** → name `satc-platform` → **Private** → no README → **Create repository**.
2. GitHub → your avatar → **Settings** → **Developer settings** → **Personal access tokens** → **Tokens (classic)** → **Generate new token (classic)** → note `cloudshell` → expiry 7 days → tick **repo** → **Generate** → copy the token.

## 6.2 Push the code from CloudShell
```bash
cd ~/satc-platform
git init -b main
git config user.name "Petrus-Louw van Rhyn"
git config user.email "VanRhynE@users.noreply.github.com"
git add . && git commit -m "SATC platform: IaC, storefront app, Lambda, pipeline config, tests"
git remote add origin https://github.com/VanRhynE/satc-platform.git
git push -u origin main        # Username: VanRhynE   Password: paste the token
```

## 6.3 Deploy the pipeline and activate the GitHub connection
```bash
./tools/deploy.sh cicd
```
Then in the console:

1. Search **CodePipeline** → left menu **Settings → Connections** → `satc-github` (*Pending*) → **Update pending connection**.
2. **Install a new app** → sign in to GitHub → **Only select repositories** → `satc-platform` → **Install** → **Connect**. The status becomes **Available**. 📸

## 6.4 Run the pipeline
1. **CodePipeline → satc-pipeline → Release change**.
2. Watch Source → Build → Deploy-Staging run.
   - 📸 the Build stage → **View details** → **Reports** tab (8 unit tests passed).
   - 📸 the **Build logs** showing ESLint, npm audit and the tests.
3. At **Approve**: **Review** → comment → **Approve**. You also get an email. 📸
4. **Deploy-Production** runs one instance at a time behind the load balancer. 📸 the full green pipeline.
5. 📸 **CodeDeploy → Deployments** → open the production deployment: lifecycle events per instance (ApplicationStop → … → ValidateService).
6. Check: `https://<cloudfront>/app/health` should now show `"version"` equal to your 7-character commit ID instead of `bootstrap`.

## 6.5 Demonstrate automatic rollback (worth doing, 10 min)
1. On GitHub, open `app/server.js` → ✏️ edit → find `status: 'ok'` in the `/health` route → change it to `status: 'broken'` → **Commit changes** to main.
2. The pipeline runs. In Deploy-Staging, `ValidateService` fails and CodeDeploy **rolls back automatically**. 📸 the failed and rolled-back deployment.
3. Edit it back to `'ok'` and commit. The pipeline goes green again.

## 6.6 Blue/green (do this LAST, on Friday, after all other screenshots)
Blue/green replaces the Auto Scaling group with a copy, so do it after your monitoring and scaling screenshots.

1. **CodeDeploy → Applications → satc-app → Deployment groups → satc-production → Edit**.
2. Deployment type: **Blue/green**. Environment configuration: **Automatically copy Amazon EC2 Auto Scaling group** → `satc-app-asg`.
3. Deployment settings: **Reroute traffic immediately**. **Terminate the original instances** after **5 minutes**.
4. Load balancer: **Application Load Balancer** → `satc-app-tg`. Rollbacks: keep **Roll back when a deployment fails** and **when alarm thresholds are met** ticked. **Save changes**. 📸
5. On GitHub, edit `app/package.json` → `"version": "1.1.0"` → commit. In the pipeline, approve production.
6. 📸 the CodeDeploy deployment page showing **Original** and **Replacement** instances and traffic shifting, then the original instances terminating.

# Part 7 — Testing (Thursday, Deliverable 5B)

## 7.1 Functional testing
```bash
cd ~/satc-platform && ./tools/functional-tests.sh
```
📸 the full output (scroll and take two or three screenshots). Every line should say **PASS**.

## 7.2 Auto-scaling trigger test
1. **Systems Manager → Run Command → Run command** → search `AWS-RunShellScript`.
2. Commands:
```bash
dnf install -y stress-ng
stress-ng --cpu 2 --timeout 900s
```
3. Targets: **Specify instance tags** → key `satc-env`, value `production` → **Add**. Untick *Enable an S3 bucket*. **Run**.
4. Within about 5–8 minutes: 📸 **EC2 → Auto Scaling groups → satc-app-asg → Activity** shows *Launching a new EC2 instance*, and 📸 **CloudWatch → Alarms** shows `TargetTracking-…-AlarmHigh` *In alarm*.
5. After 15 minutes the stress stops, and later it scales back in. 📸 the scale-in activity if you have time.

## 7.3 Security testing
```bash
./tools/security-tests.sh        # SQLi, XSS, Log4Shell, LFI, auth bypass, encryption, public access, Config, CloudTrail
./tools/rate-limit-test.sh       # WAF blocks your IP (read from X-Forwarded-For) after ~2000 requests in 5 min
```
📸 both outputs. Then:

- 📸 **WAF & Shield → Web ACLs → satc-waf → Overview / Sampled requests**: the blocked SQLi, XSS and rate-limit requests.
- **Vulnerability scanning** (Inspector substitute, because Inspector isn't available on this account type):
  1. **Systems Manager → Run Command → Run command** → search `AWS-RunPatchBaseline` → Operation **Scan** → Targets: **Specify instance tags** `satc-env` = `production` and again for `staging` → untick S3 → **Run**.
  2. After about 3 minutes: 📸 **Systems Manager → Compliance** (patch compliance per instance) and **Fleet Manager → an instance → Patches**.
  3. In the write-up: "Amazon Inspector is not available on the AWS new-experience account. Patch Manager was used to scan the EC2 fleet for missing security patches against the AWS default patch baseline (critical and important updates), which is the same CVE-driven check Inspector performs for OS packages."
- 📸 **Config → Rules** (compliance) and **CloudTrail → Event history**.

> Your IP is blocked by the rate-limit rule for about 5 minutes after `rate-limit-test.sh`. Wait before browsing again.

## 7.4 Database failover test (impressive, 5 min)
**RDS → satc-postgres → Actions → Reboot** → tick **Reboot with failover?** → Confirm. While it fails over, refresh `/app/db` in your browser.

📸 RDS → **Logs & events** → *Multi-AZ instance failover started / completed*, and the **Configuration** tab showing the primary and secondary AZs swapped.

## 7.5 DLQ test
```bash
CF=$(aws cloudformation describe-stacks --stack-name satc-app --query "Stacks[0].Outputs[?OutputKey=='CloudFrontDomain'].OutputValue" --output text)
curl -s -X POST "https://$CF/api/orders" -H "Authorization: $(./tools/token.sh)" -H 'Content-Type: application/json' \
  -d '{"product_id":"POT-002","centre_id":"BW-GAB","qty":1,"simulate_failure":true}'
```
After about 3–4 minutes: 📸 **SQS → satc-orders-dlq** (1 message available), plus the alarm email.

## 7.6 Performance testing with JMeter (on your PC)
1. Install **Java 21**: **adoptium.net** → Temurin 21 LTS → Windows .msi.
2. **jmeter.apache.org** → Download Releases → **apache-jmeter-5.6.3.zip** → extract to `C:\jmeter`.
3. Get `tests\jmeter\satc-load-test.jmx` from the zip.
4. Switch the WAF rate limit to *Count*, otherwise WAF blocks your own load test. That is itself a finding worth one line in the report. In CloudShell:
```bash
RATE_LIMIT_ACTION=Count ./tools/deploy.sh security
```
5. 📸 **The GUI** (for the screenshot of the plan): `C:\jmeter\bin\jmeter.bat` → File → Open → the .jmx → click **100 shoppers**.
6. **Run the test** (Command Prompt, from the folder with the .jmx):
```
C:\jmeter\bin\jmeter.bat -n -t satc-load-test.jmx -JHOST=dxxxx.cloudfront.net -l results.jtl -e -o jmeter-report
```
7. Open `jmeter-report\index.html`. 📸 the **Statistics** table (samples, error %, average and 95th-percentile response time, throughput). 📸 **Charts → Response Times Over Time**.
8. During and after the test: 📸 the CloudWatch dashboard, the X-Ray trace map, **Logs Insights → SATC/Latency percentiles**, and **CloudFront → Monitoring**.
9. Restore the WAF rule: `./tools/deploy.sh security`. RATE_LIMIT_ACTION defaults back to Block.

> Dynamic requests travel from South Africa to Stockholm and back (about 170–200 ms round-trip). Say this in the analysis. It's the strongest argument for af-south-1 (Cape Town) in production.

# Part 8 — Evidence document
Use `SATC_Evidence_Template.docx` (Claude will send it). Each heading already has the explanation paragraph. You paste the screenshots under the matching 📸 markers.

# Part 9 — Teardown (Friday, after submitting)
```bash
cd ~/satc-platform && ./tools/teardown.sh      # type DELETE
```
It takes 30–60 minutes. Afterwards:

- **CloudShell → Actions → Delete AWS CloudShell home directory** (optional)
- Next day, **Billing → Bills**: check there are no running charges.

📸 the empty CloudFormation Stacks page. That's evidence for "all services terminated after demonstration".

# Troubleshooting

| Symptom | Fix |
|---|---|
| `satc-data` fails with a Free plan or instance-class message | See the box in 2.2: set `MULTI_AZ=false`/`READ_REPLICA=false` and redeploy |
| Stack stuck in `ROLLBACK_COMPLETE` | `aws cloudformation delete-stack --stack-name <name>`, then deploy again |
| Targets *unhealthy* for more than 10 min | EC2 → instance → Connect → Session Manager → `sudo tail -50 /var/log/satc-bootstrap.log` and `sudo tail -50 /var/log/satc/app.log` → send to Claude |
| Website shows old content | `aws cloudfront create-invalidation --distribution-id <id> --paths "/*"` |
| `deploy.sh: Permission denied` | `chmod +x tools/*.sh` |
| Pipeline Source stage fails | The GitHub connection is still *Pending* (step 6.3). If the connection can't be created on this account type, tell Claude: the fallback is AWS CodeCommit as the source, which the brief also allows |
| You locked yourself out after joining satc-administrators | Sign out and back in **with MFA**. The group needs an MFA session |
