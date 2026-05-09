# FruitHarvest Python CDK

This is a regenerated **Python AWS CDK v2** version of the FruitHarvest frontend/backend separation design.

It avoids the TypeScript `bin/app.ts` issue and also removes the two constructs that triggered your previous CDK asset publishing failure:

- `autoDeleteObjects: true`
- `BucketDeployment`

Because of that, this version is more classroom/lab friendly when the default CDK bootstrap bucket is inaccessible.

---

## Architecture

```text
Browser
  ├── CloudFront HTTPS
  │     └── Private S3 frontend bucket
  │
  └── Public ALB HTTP :80
        └── Private EC2 Auto Scaling Group
              └── Nginx :80 -> Node.js Express :3000
                    ├── DynamoDB Products table
                    ├── DynamoDB Inventory table
                    ├── DynamoDB Idempotency table
                    └── S3 product image bucket
```

---

## Project Structure

```text
fruitharvest-python-cdk/
├── app.py
├── cdk.json
├── requirements.txt
├── frontend/
│   └── index.html
├── user_data/
│   └── ec2_userdata.sh
└── fruitharvest_python_cdk/
    ├── network_stack.py
    ├── storage_stack.py
    ├── backend_stack.py
    └── frontend_stack.py
```

---

## Deploy

### 1. Create virtual environment

Windows PowerShell:

```powershell
python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r requirements.txt
```

macOS/Linux:

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
```

### 2. Confirm AWS account

```bash
aws sts get-caller-identity
```

### 3. Choose region

Default region is Singapore:

```text
ap-southeast-1
```

To use another region, pass the CDK context value `region`. For example, Tokyo uses:

```text
ap-northeast-1
```

### 4. Bootstrap CDK

You must bootstrap **once per AWS account and region** before the first CDK deployment.

For Singapore:

```bash
cdk bootstrap aws://628902727523/ap-southeast-1 --qualifier fh2026
```

For Tokyo:

```bash
cdk bootstrap aws://628902727523/ap-northeast-1 --qualifier fh2026
```

This project uses the custom qualifier `fh2026` in `cdk.json` so CDK creates/uses a bootstrap bucket like:

```text
cdk-fh2026-assets-628902727523-REGION
```

This avoids the old inaccessible default bootstrap bucket:

```text
cdk-hnb659fds-assets-628902727523-ap-northeast-1
```

### 5. Synthesize and deploy

To deploy to Singapore:

```bash
cdk synth
cdk deploy --all
```

To deploy to Tokyo:

```bash
cdk synth -c region=ap-northeast-1
cdk deploy --all -c region=ap-northeast-1
```

---

## If bootstrap bucket still causes issues

Use a new bootstrap qualifier so CDK does not use the inaccessible bucket:

Singapore:

```bash
cdk bootstrap aws://628902727523/ap-southeast-1 --qualifier fh2026
cdk deploy --all -c region=ap-southeast-1 --context @aws-cdk/core:bootstrapQualifier=fh2026
```

Tokyo:

```bash
cdk bootstrap aws://628902727523/ap-northeast-1 --qualifier fh2026
cdk deploy --all -c region=ap-northeast-1 --context @aws-cdk/core:bootstrapQualifier=fh2026
```

The project already includes this in `cdk.json`:

```json
{
  "context": {
    "@aws-cdk/core:bootstrapQualifier": "fh2026"
  }
}
```

---

## Frontend Upload

This regenerated version does **not** use `BucketDeployment`, because that requires CDK to publish Lambda/assets to the bootstrap bucket.

After deployment, copy the output values:

- `FruitHarvestFrontendStack.FrontendBucketName`
- `FruitHarvestBackendStack.BackendAlbUrl`

Create `frontend/config.js`:

```bash
cat > frontend/config.js <<EOF
window.FRUIT_HARVEST_CONFIG = { API_URL: "http://YOUR-ALB-DNS-NAME" };
EOF
```

On Windows PowerShell:

```powershell
Set-Content -Path frontend\config.js -Value 'window.FRUIT_HARVEST_CONFIG = { API_URL: "http://YOUR-ALB-DNS-NAME" };'
```

Upload frontend files:

```bash
aws s3 sync frontend/ s3://YOUR-FRONTEND-BUCKET-NAME/ --delete

```
aws s3 sync frontend/ s3://fruitharvestfrontendstack-frontendbucketefe2e19c-qgm9zyhjuprz/ --delete `
  --cache-control "no-cache, no-store, must-revalidate" 


Production upload commands

PowerShell:

$BUCKET="YOUR-FRONTEND-BUCKET-NAME"

# 1. Upload versioned/static assets with long cache
aws s3 sync frontend/ s3://$BUCKET/ `
  --exclude "index.html" `
  --exclude "config.js" `
  --cache-control "public, max-age=31536000, immutable" `
  --delete

# 2. Upload index.html with no-cache
aws s3 cp frontend/index.html s3://$BUCKET/index.html `
  --cache-control "no-cache, no-store, must-revalidate" `
  --content-type "text/html"

# 3. Upload config.js with no-cache
aws s3 cp frontend/config.js s3://$BUCKET/config.js `
  --cache-control "no-cache, no-store, must-revalidate" `
  --content-type "application/javascript"

  aws s3 cp frontend/config.js s3://fruitharvestfrontendstack-frontendbucketefe2e19c-qgm9zyhjuprz/ `
  --cache-control "no-cache, no-store, must-revalidate" `
  --content-type "application/javascript"




Then open the `FrontendUrl` CloudFront output.

---

## Useful Health Checks

Backend ALB:

```bash
curl http://YOUR-ALB-DNS-NAME/health
curl http://YOUR-ALB-DNS-NAME/ready
curl http://YOUR-ALB-DNS-NAME/health/deep
```

---

## Important Production Note

This lab design uses:

```text
CloudFront HTTPS frontend -> HTTP ALB backend
```

For production, use:

```text
https://app.fruitharvest.com -> CloudFront -> S3
https://api.fruitharvest.com -> ALB HTTPS + ACM -> private EC2 backend
```

Otherwise browsers may block API calls due to mixed content when the UI is served over HTTPS and the API uses plain HTTP.


![alt text](<WhatsApp Image 2026-05-09 at 15.32.17.jpeg>)

postmane documentation: https://documenter.getpostman.com/view/1200401/2sBXqNmJ5u
