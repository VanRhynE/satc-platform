'use strict';
// Pure business rules - unit tested in CodeBuild.

const CURRENCIES = ['USD', 'ZAR', 'BWP', 'NAD'];
const COOPERATIVE_COMMISSION = 0.15; // 15% retained by SATC, 85% paid to the artisan

function validateOrder(order) {
  const errors = [];
  if (!order || typeof order !== 'object') return ['order body is required'];
  if (!order.customer_email || !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(order.customer_email)) errors.push('valid customer_email is required');
  if (order.currency && !CURRENCIES.includes(order.currency)) errors.push(`currency must be one of ${CURRENCIES.join(', ')}`);
  if (!Array.isArray(order.items) || order.items.length === 0) errors.push('at least one item is required');
  else if (order.items.length > 50) errors.push('maximum 50 items per order');
  else {
    order.items.forEach((it, i) => {
      if (!it.product_id || typeof it.product_id !== 'string') errors.push(`items[${i}].product_id is required`);
      if (!Number.isInteger(it.qty) || it.qty < 1 || it.qty > 100) errors.push(`items[${i}].qty must be an integer 1-100`);
      if (typeof it.unit_price !== 'number' || it.unit_price <= 0) errors.push(`items[${i}].unit_price must be positive`);
    });
  }
  return errors;
}

function roundMoney(n) {
  return Math.round(n * 100) / 100;
}

function calculateTotals(items) {
  const subtotal = roundMoney(items.reduce((s, it) => s + it.qty * it.unit_price, 0));
  const commission = roundMoney(subtotal * COOPERATIVE_COMMISSION);
  return { subtotal, commission, artisan_payout: roundMoney(subtotal - commission) };
}

module.exports = { validateOrder, calculateTotals, roundMoney, COOPERATIVE_COMMISSION, CURRENCIES };
