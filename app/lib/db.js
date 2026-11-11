'use strict';
const fs = require('fs');
const path = require('path');
const { Pool } = require('pg');
const { SecretsManagerClient, GetSecretValueCommand } = require('@aws-sdk/client-secrets-manager');

const CA_PATH = '/opt/satc/rds-global-bundle.pem';
const sm = new SecretsManagerClient({});
let primary = null;
let replica = null;

async function credentials() {
  const out = await sm.send(new GetSecretValueCommand({ SecretId: process.env.DB_SECRET_ARN }));
  return JSON.parse(out.SecretString);
}

function ssl() {
  return fs.existsSync(CA_PATH) ? { ca: fs.readFileSync(CA_PATH, 'utf8'), rejectUnauthorized: true } : { rejectUnauthorized: false };
}

async function buildPools() {
  const c = await credentials();
  const base = { user: c.username, password: c.password, database: 'satc', port: 5432, ssl: ssl(), max: 10, idleTimeoutMillis: 30000, connectionTimeoutMillis: 5000 };
  primary = new Pool({ ...base, host: process.env.DB_HOST });
  replica = process.env.DB_REPLICA_HOST ? new Pool({ ...base, host: process.env.DB_REPLICA_HOST }) : primary;
}

// RDS rotates the managed password; on an auth failure, rebuild pools with fresh credentials once.
async function query(sql, params = [], { readOnly = false } = {}) {
  if (!primary) await buildPools();
  try {
    return await (readOnly ? replica : primary).query(sql, params);
  } catch (err) {
    if (err.code === '28P01') {
      await buildPools();
      return (readOnly ? replica : primary).query(sql, params);
    }
    throw err;
  }
}

async function transaction(fn) {
  if (!primary) await buildPools();
  const client = await primary.connect();
  try {
    await client.query('BEGIN');
    const result = await fn(client);
    await client.query('COMMIT');
    return result;
  } catch (err) {
    await client.query('ROLLBACK');
    throw err;
  } finally {
    client.release();
  }
}

async function migrate() {
  const sql = fs.readFileSync(path.join(__dirname, '..', 'schema.sql'), 'utf8');
  await query(sql);
}

module.exports = { query, transaction, migrate };
