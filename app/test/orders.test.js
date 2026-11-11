'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { validateOrder, calculateTotals, roundMoney } = require('../lib/orders');

const good = { customer_email: 'buyer@example.com', currency: 'USD', items: [{ product_id: 'POT-001', qty: 2, unit_price: 45 }] };

test('accepts a valid order', () => {
  assert.deepEqual(validateOrder(good), []);
});

test('rejects missing / malformed email', () => {
  assert.ok(validateOrder({ ...good, customer_email: 'nope' }).some((e) => e.includes('customer_email')));
});

test('rejects empty item list', () => {
  assert.ok(validateOrder({ ...good, items: [] }).length > 0);
});

test('rejects non-integer and out-of-range quantity', () => {
  assert.ok(validateOrder({ ...good, items: [{ product_id: 'X', qty: 1.5, unit_price: 10 }] }).length > 0);
  assert.ok(validateOrder({ ...good, items: [{ product_id: 'X', qty: 0, unit_price: 10 }] }).length > 0);
  assert.ok(validateOrder({ ...good, items: [{ product_id: 'X', qty: 101, unit_price: 10 }] }).length > 0);
});

test('rejects unsupported currency', () => {
  assert.ok(validateOrder({ ...good, currency: 'EUR' }).some((e) => e.includes('currency')));
});

test('rejects SQL-injection style product ids only by type, never builds SQL from input', () => {
  // product ids are passed as bound parameters; validation only checks presence/type
  assert.deepEqual(validateOrder({ ...good, items: [{ product_id: "1' OR '1'='1", qty: 1, unit_price: 5 }] }), []);
});

test('calculates subtotal, 15% commission and artisan payout', () => {
  const t = calculateTotals([{ qty: 2, unit_price: 45 }, { qty: 1, unit_price: 19.99 }]);
  assert.equal(t.subtotal, 109.99);
  assert.equal(t.commission, 16.5);
  assert.equal(t.artisan_payout, 93.49);
});

test('rounds money to 2 decimals', () => {
  assert.equal(roundMoney(10.005 + 0.0001), 10.01);
  assert.equal(roundMoney(3.14159), 3.14);
});
