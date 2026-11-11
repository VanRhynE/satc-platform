'use strict';
/*
 * SATC storefront / admin API (EC2 tier, behind ALB at /app/*).
 * Reads catalogue + stock from DynamoDB (cached in Redis), writes orders to RDS PostgreSQL
 * (primary), reads reports from the RDS read replica, publishes custom CloudWatch metrics.
 */
const express = require('express');
const os = require('os');
const crypto = require('crypto');
const { DynamoDBClient } = require('@aws-sdk/client-dynamodb');
const { DynamoDBDocumentClient, ScanCommand } = require('@aws-sdk/lib-dynamodb');
const { CloudWatchClient, PutMetricDataCommand } = require('@aws-sdk/client-cloudwatch');
const db = require('./lib/db');
const { validateOrder, calculateTotals } = require('./lib/orders');
const pkg = require('./package.json');

const PORT = Number(process.env.PORT || 80);
const ddb = DynamoDBDocumentClient.from(new DynamoDBClient({}));
const cw = new CloudWatchClient({});
const app = express();
app.use(express.json({ limit: '100kb' }));

// ---------- instance identity (IMDSv2) ----------
const meta = { instance_id: os.hostname(), az: 'unknown', environment: process.env.APP_ENV || 'unknown' };
async function loadMetadata() {
  try {
    const token = await (await fetch('http://169.254.169.254/latest/api/token', { method: 'PUT', headers: { 'X-aws-ec2-metadata-token-ttl-seconds': '300' } })).text();
    const get = async (p) => (await fetch(`http://169.254.169.254/latest/meta-data/${p}`, { headers: { 'X-aws-ec2-metadata-token': token } })).text();
    meta.instance_id = await get('instance-id');
    meta.az = await get('placement/availability-zone');
    const env = await fetch('http://169.254.169.254/latest/meta-data/tags/instance/satc-env', { headers: { 'X-aws-ec2-metadata-token': token } });
    if (env.ok) meta.environment = await env.text();
  } catch { /* not on EC2 (local dev) */ }
}

// ---------- optional Redis cache ----------
let redis = null;
async function connectRedis() {
  if (!process.env.REDIS_HOST) return;
  try {
    const { createClient } = require('redis');
    redis = createClient({ url: `rediss://${process.env.REDIS_HOST}:6379`, socket: { connectTimeout: 3000, reconnectStrategy: (n) => Math.min(n * 500, 5000) } });
    redis.on('error', (e) => log('warn', 'redis error', { error: e.message }));
    await redis.connect();
  } catch (e) {
    log('warn', 'redis unavailable, continuing without cache', { error: e.message });
    redis = null;
  }
}
async function cached(key, ttl, loader) {
  if (redis && redis.isReady) {
    const hit = await redis.get(key).catch(() => null);
    if (hit) { metrics.cacheHits++; return { data: JSON.parse(hit), cache: 'HIT' }; }
  }
  const data = await loader();
  if (redis && redis.isReady) await redis.set(key, JSON.stringify(data), { EX: ttl }).catch(() => null);
  return { data, cache: redis && redis.isReady ? 'MISS' : 'DISABLED' };
}

// ---------- logging + custom metrics ----------
function log(level, msg, extra = {}) {
  process.stdout.write(JSON.stringify({ ts: new Date().toISOString(), level, msg, instance: meta.instance_id, ...extra }) + '\n');
}
const metrics = { requests: 0, errors: 0, latencyMs: 0, cacheHits: 0, ordersCreated: 0 };
app.use((req, res, next) => {
  const start = process.hrtime.bigint();
  res.on('finish', () => {
    const ms = Number(process.hrtime.bigint() - start) / 1e6;
    metrics.requests++; metrics.latencyMs += ms;
    if (res.statusCode >= 500) metrics.errors++;
    log('info', 'request', { method: req.method, path: req.path, status: res.statusCode, latency_ms: Math.round(ms) });
  });
  next();
});
async function flushMetrics() {
  if (metrics.requests === 0) return;
  const m = { ...metrics }; Object.keys(metrics).forEach((k) => { metrics[k] = 0; });
  const dims = [{ Name: 'Environment', Value: meta.environment }];
  try {
    await cw.send(new PutMetricDataCommand({ Namespace: 'SATC/App', MetricData: [
      { MetricName: 'Requests', Value: m.requests, Unit: 'Count', Dimensions: dims },
      { MetricName: 'ServerErrors', Value: m.errors, Unit: 'Count', Dimensions: dims },
      { MetricName: 'AvgLatency', Value: m.latencyMs / m.requests, Unit: 'Milliseconds', Dimensions: dims },
      { MetricName: 'CacheHits', Value: m.cacheHits, Unit: 'Count', Dimensions: dims },
      { MetricName: 'OrdersCreated', Value: m.ordersCreated, Unit: 'Count', Dimensions: dims },
    ] }));
  } catch (e) { log('warn', 'metric publish failed', { error: e.message }); }
}
setInterval(flushMetrics, 60000).unref();

const r = express.Router();

r.get('/health', (_req, res) => {
  res.json({ status: 'ok', service: 'satc-storefront', version: process.env.APP_VERSION || pkg.version, ...meta, uptime_s: Math.round(process.uptime()) });
});

r.get('/db', async (_req, res, next) => {
  try {
    const p = await db.query('SELECT version() AS version, now() AS server_time, inet_server_addr() AS server_ip');
    const rep = await db.query('SELECT pg_is_in_recovery() AS is_replica, inet_server_addr() AS server_ip', [], { readOnly: true });
    res.json({ primary: p.rows[0], read_endpoint: rep.rows[0] });
  } catch (e) { next(e); }
});

r.get('/products', async (_req, res, next) => {
  try {
    const { data, cache } = await cached('catalogue:all', 300, async () => {
      const [cat, inv] = await Promise.all([
        ddb.send(new ScanCommand({ TableName: process.env.CATALOGUE_TABLE })),
        ddb.send(new ScanCommand({ TableName: process.env.INVENTORY_TABLE })),
      ]);
      const stock = {};
      (inv.Items || []).forEach((i) => { stock[i.product_id] = (stock[i.product_id] || 0) + Number(i.stock || 0); });
      return (cat.Items || []).map((p) => ({ ...p, stock: stock[p.product_id] || 0 })).sort((a, b) => a.product_id.localeCompare(b.product_id));
    });
    res.set('X-App-Cache', cache).json({ count: data.length, products: data });
  } catch (e) { next(e); }
});

// Session demo: visit counter stored in Redis with a 3600 s TTL
r.get('/session', async (req, res) => {
  const sid = (req.headers.cookie || '').match(/satc_sid=([a-f0-9-]+)/)?.[1] || crypto.randomUUID();
  res.cookie('satc_sid', sid, { httpOnly: true, secure: true, sameSite: 'lax', maxAge: 3600000 });
  if (!redis || !redis.isReady) return res.json({ session_id: sid, store: 'none' });
  const visits = await redis.incr(`session:${sid}`);
  await redis.expire(`session:${sid}`, 3600);
  res.json({ session_id: sid, visits, ttl_seconds: await redis.ttl(`session:${sid}`), store: 'elasticache-redis' });
});

r.get('/orders', async (_req, res, next) => {
  try {
    const q = await db.query(
      `SELECT o.order_id, c.email, o.status, o.currency, o.subtotal, o.created_at
         FROM orders o JOIN customers c USING (customer_id)
        ORDER BY o.created_at DESC LIMIT 20`, [], { readOnly: true });
    res.json({ count: q.rowCount, orders: q.rows, served_by: 'read-replica' });
  } catch (e) { next(e); }
});

r.get('/stats', async (_req, res, next) => {
  try {
    const q = await db.query(
      `SELECT ce.centre_id, ce.name, ce.country, COUNT(DISTINCT a.artisan_id) AS artisans
         FROM centres ce LEFT JOIN artisans a USING (centre_id)
        GROUP BY ce.centre_id, ce.name, ce.country ORDER BY ce.centre_id`, [], { readOnly: true });
    const t = await db.query(`SELECT COUNT(*)::int AS orders, COALESCE(SUM(subtotal),0)::numeric AS revenue FROM orders`, [], { readOnly: true });
    res.json({ centres: q.rows, totals: t.rows[0] });
  } catch (e) { next(e); }
});

r.post('/orders', async (req, res, next) => {
  const errors = validateOrder(req.body);
  if (errors.length) return res.status(400).json({ errors });
  const totals = calculateTotals(req.body.items);
  try {
    const order = await db.transaction(async (c) => {
      const cust = await c.query(
        `INSERT INTO customers (email, country) VALUES ($1, $2)
         ON CONFLICT (email) DO UPDATE SET email = EXCLUDED.email RETURNING customer_id`,
        [req.body.customer_email.toLowerCase(), req.body.country || null]);
      const o = await c.query(
        `INSERT INTO orders (customer_id, currency, subtotal, commission, artisan_payout)
         VALUES ($1, $2, $3, $4, $5) RETURNING order_id, status, created_at`,
        [cust.rows[0].customer_id, req.body.currency || 'USD', totals.subtotal, totals.commission, totals.artisan_payout]);
      let line = 1;
      for (const it of req.body.items) {
        await c.query(
          'INSERT INTO order_items (order_id, line_no, product_id, qty, unit_price) VALUES ($1, $2, $3, $4, $5)',
          [o.rows[0].order_id, line++, it.product_id, it.qty, it.unit_price]);
      }
      return { ...o.rows[0], ...totals };
    });
    metrics.ordersCreated++;
    res.status(201).json(order);
  } catch (e) { next(e); }
});

app.use('/app', r);
app.get('/', (_req, res) => res.redirect('/app/health'));

app.use((err, _req, res, _next) => {
  log('error', 'unhandled', { error: err.message, code: err.code });
  res.status(500).json({ error: 'internal error' });
});

async function main() {
  await loadMetadata();
  await connectRedis();
  try { await db.migrate(); log('info', 'schema migrated'); } catch (e) { log('error', 'migration failed - will retry on demand', { error: e.message }); }
  app.listen(PORT, () => log('info', `listening on ${PORT}`, { version: process.env.APP_VERSION || pkg.version }));
}

if (require.main === module) main();
module.exports = { app };
