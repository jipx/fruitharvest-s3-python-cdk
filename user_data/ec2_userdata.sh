#!/bin/bash
set -euo pipefail

exec > >(tee /var/log/user-data.log | logger -t user-data -s 2>/dev/console) 2>&1

AWS_REGION="__AWS_REGION__"
S3_BUCKET_NAME="__S3_BUCKET_NAME__"
PRODUCTS_TABLE="__PRODUCTS_TABLE__"
INVENTORY_TABLE="__INVENTORY_TABLE__"
IDEMPOTENCY_TABLE="__IDEMPOTENCY_TABLE__"
APP_DIR="/opt/fruitharvest-backend"

export AWS_REGION S3_BUCKET_NAME PRODUCTS_TABLE INVENTORY_TABLE IDEMPOTENCY_TABLE

dnf update -y
dnf install -y nodejs npm nginx
npm install -g pm2

mkdir -p "$APP_DIR/src"
cd "$APP_DIR"

cat > package.json <<'JSON'
{
  "name": "fruitharvest-backend",
  "version": "1.0.0",
  "main": "src/app.js",
  "scripts": {
    "start": "node src/app.js"
  },
  "dependencies": {
    "@aws-sdk/client-dynamodb": "^3.600.0",
    "@aws-sdk/lib-dynamodb": "^3.600.0",
    "@aws-sdk/client-s3": "^3.600.0",
    "@aws-sdk/s3-request-presigner": "^3.600.0",
    "cors": "^2.8.5",
    "express": "^4.19.2",
    "uuid": "^9.0.1"
  }
}
JSON

cat > src/app.js <<'JS'
const express = require('express');
const cors = require('cors');
const { v4: uuidv4 } = require('uuid');
const { DynamoDBClient } = require('@aws-sdk/client-dynamodb');
const { DynamoDBDocumentClient, PutCommand, GetCommand, ScanCommand, DeleteCommand } = require('@aws-sdk/lib-dynamodb');
const { S3Client, PutObjectCommand } = require('@aws-sdk/client-s3');
const { getSignedUrl } = require('@aws-sdk/s3-request-presigner');

const app = express();
const port = process.env.PORT || 3000;
const region = process.env.AWS_REGION || 'ap-southeast-1';

const PRODUCTS_TABLE = process.env.PRODUCTS_TABLE;
const INVENTORY_TABLE = process.env.INVENTORY_TABLE;
const IDEMPOTENCY_TABLE = process.env.IDEMPOTENCY_TABLE;
const S3_BUCKET_NAME = process.env.S3_BUCKET_NAME;

const ddb = DynamoDBDocumentClient.from(new DynamoDBClient({ region }));
const s3 = new S3Client({ region });

app.use(cors());
app.use(express.json({ limit: '1mb' }));

function requireString(value, name) {
  if (typeof value !== 'string' || value.trim().length === 0) {
    const err = new Error(`${name} is required`);
    err.statusCode = 400;
    throw err;
  }
  return value.trim();
}

function requireNumber(value, name) {
  const numberValue = Number(value);
  if (!Number.isFinite(numberValue) || numberValue < 0) {
    const err = new Error(`${name} must be a non-negative number`);
    err.statusCode = 400;
    throw err;
  }
  return numberValue;
}

app.get('/health', (req, res) => {
  res.json({ status: 'ok', service: 'fruitharvest-api', timestamp: new Date().toISOString() });
});

app.get('/ready', (req, res) => {
  res.json({ ready: true, tables: { PRODUCTS_TABLE, INVENTORY_TABLE, IDEMPOTENCY_TABLE }, bucket: S3_BUCKET_NAME });
});

app.get('/health/deep', async (req, res, next) => {
  try {
    await ddb.send(new ScanCommand({ TableName: PRODUCTS_TABLE, Limit: 1 }));
    res.json({ status: 'ok', dynamodb: 'reachable', s3Bucket: S3_BUCKET_NAME });
  } catch (err) {
    next(err);
  }
});

app.post('/api/v1/upload-url', async (req, res, next) => {
  try {
    const fileName = requireString(req.body.fileName || 'product-image.jpg', 'fileName');
    const contentType = requireString(req.body.contentType || 'image/jpeg', 'contentType');
    const safeName = fileName.replace(/[^a-zA-Z0-9._-]/g, '-');
    const imageKey = `products/${uuidv4()}-${safeName}`;
    const command = new PutObjectCommand({ Bucket: S3_BUCKET_NAME, Key: imageKey, ContentType: contentType });
    const uploadUrl = await getSignedUrl(s3, command, { expiresIn: 300 });
    res.json({ uploadUrl, imageKey, expiresInSeconds: 300 });
  } catch (err) {
    next(err);
  }
});

app.post('/api/v1/products', async (req, res, next) => {
  try {
    const idempotencyKey = req.header('Idempotency-Key');
    if (idempotencyKey) {
      const existing = await ddb.send(new GetCommand({ TableName: IDEMPOTENCY_TABLE, Key: { idempotencyKey } }));
      if (existing.Item) return res.status(200).json(existing.Item.responseBody);
    }

    const now = new Date().toISOString();
    const product = {
      productId: uuidv4(),
      name: requireString(req.body.name, 'name'),
      sku: requireString(req.body.sku, 'sku'),
      price: requireNumber(req.body.price, 'price'),
      category: req.body.category || 'General',
      unit: req.body.unit || 'each',
      description: req.body.description || '',
      imageKey: req.body.imageKey || null,
      status: 'ACTIVE',
      createdAt: now,
      updatedAt: now
    };

    await ddb.send(new PutCommand({ TableName: PRODUCTS_TABLE, Item: product }));

    if (idempotencyKey) {
      await ddb.send(new PutCommand({
        TableName: IDEMPOTENCY_TABLE,
        Item: {
          idempotencyKey,
          responseBody: product,
          expiresAt: Math.floor(Date.now() / 1000) + 86400
        }
      }));
    }

    res.status(201).json(product);
  } catch (err) {
    next(err);
  }
});

app.get('/api/v1/products', async (req, res, next) => {
  try {
    const result = await ddb.send(new ScanCommand({ TableName: PRODUCTS_TABLE, Limit: 100 }));
    res.json({ items: result.Items || [] });
  } catch (err) {
    next(err);
  }
});

app.get('/api/v1/products/:productId', async (req, res, next) => {
  try {
    const result = await ddb.send(new GetCommand({ TableName: PRODUCTS_TABLE, Key: { productId: req.params.productId } }));
    if (!result.Item) return res.status(404).json({ error: 'Product not found' });
    res.json(result.Item);
  } catch (err) {
    next(err);
  }
});

app.put('/api/v1/products/:productId', async (req, res, next) => {
  try {
    const existing = await ddb.send(new GetCommand({ TableName: PRODUCTS_TABLE, Key: { productId: req.params.productId } }));
    if (!existing.Item) return res.status(404).json({ error: 'Product not found' });
    const updated = { ...existing.Item, ...req.body, productId: req.params.productId, updatedAt: new Date().toISOString() };
    await ddb.send(new PutCommand({ TableName: PRODUCTS_TABLE, Item: updated }));
    res.json(updated);
  } catch (err) {
    next(err);
  }
});

app.delete('/api/v1/products/:productId', async (req, res, next) => {
  try {
    await ddb.send(new DeleteCommand({ TableName: PRODUCTS_TABLE, Key: { productId: req.params.productId } }));
    res.status(204).send();
  } catch (err) {
    next(err);
  }
});

app.get('/api/v1/inventory/:productId', async (req, res, next) => {
  try {
    const result = await ddb.send(new ScanCommand({
      TableName: INVENTORY_TABLE,
      FilterExpression: 'productId = :productId',
      ExpressionAttributeValues: { ':productId': req.params.productId }
    }));
    res.json({ items: result.Items || [] });
  } catch (err) {
    next(err);
  }
});

app.put('/api/v1/inventory/:productId', async (req, res, next) => {
  try {
    const warehouseId = requireString(req.body.warehouseId || 'WH01', 'warehouseId');
    const stock = requireNumber(req.body.stock, 'stock');
    const item = { productId: req.params.productId, warehouseId, stock, updatedAt: new Date().toISOString() };
    await ddb.send(new PutCommand({ TableName: INVENTORY_TABLE, Item: item }));
    res.json(item);
  } catch (err) {
    next(err);
  }
});

app.use((err, req, res, next) => {
  console.error(err);
  res.status(err.statusCode || 500).json({ error: err.message || 'Internal server error' });
});

app.listen(port, () => console.log(`FruitHarvest API listening on port ${port}`));
JS

npm install

cat > /etc/systemd/system/fruitharvest-api.service <<EOF2
[Unit]
Description=FruitHarvest Node.js API
After=network.target

[Service]
Type=simple
WorkingDirectory=$APP_DIR
Environment=PORT=3000
Environment=AWS_REGION=$AWS_REGION
Environment=S3_BUCKET_NAME=$S3_BUCKET_NAME
Environment=PRODUCTS_TABLE=$PRODUCTS_TABLE
Environment=INVENTORY_TABLE=$INVENTORY_TABLE
Environment=IDEMPOTENCY_TABLE=$IDEMPOTENCY_TABLE
ExecStart=/usr/bin/node $APP_DIR/src/app.js
Restart=always
RestartSec=5
User=root

[Install]
WantedBy=multi-user.target
EOF2

systemctl daemon-reload
systemctl enable fruitharvest-api
systemctl restart fruitharvest-api

cat > /etc/nginx/conf.d/fruitharvest.conf <<'NGINX'
server {
  listen 80;

  location /health {
    proxy_pass http://localhost:3000/health;
  }

  location / {
    proxy_pass http://localhost:3000;
    proxy_http_version 1.1;
    proxy_set_header Host $host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
  }
}
NGINX

systemctl enable nginx
systemctl restart nginx
