import assert from 'node:assert/strict';
import test from 'node:test';
import {
  classifyAccountQuota,
  freshAccountQuotaState,
} from './task-run-account.ts';

const snapshot = {
  isUnlimitedEntitlement: false,
  entitlementRequests: 100,
  usedRequests: 25,
  usageAllowedWithExhaustedQuota: false,
  remainingPercentage: 75,
  overage: 0,
  overageAllowedWithExhaustedQuota: false,
};

test('quota classification switches only on recognized exhausted entitlements', () => {
  assert.equal(classifyAccountQuota({ quotaSnapshots: { ai_credits: snapshot } }), 'available');
  assert.equal(classifyAccountQuota({
    quotaSnapshots: { ai_credits: { ...snapshot, usedRequests: 100, remainingPercentage: 0 } },
  }), 'exhausted');
  assert.equal(classifyAccountQuota({
    quotaSnapshots: { premium_requests: { ...snapshot, isUnlimitedEntitlement: true } },
  }), 'available');
  assert.equal(classifyAccountQuota({ quotaSnapshots: { future_quota: snapshot } }), 'unknown');
  assert.equal(classifyAccountQuota({}), 'unknown');
});

test('cached quotas must be ready and no older than five minutes', () => {
  const now = new Date('2026-12-07T18:00:00.000Z');
  const fresh = {
    status: 'READY',
    fetchedAt: new Date(now.getTime() - 60_000),
    quota: { quotaSnapshots: { ai_credits: snapshot } },
  };
  assert.equal(freshAccountQuotaState(fresh, now), 'available');
  assert.equal(freshAccountQuotaState({
    ...fresh, fetchedAt: new Date(now.getTime() - 6 * 60_000),
  }, now), null);
  assert.equal(freshAccountQuotaState({ ...fresh, status: 'FAILED' }, now), null);
  assert.equal(freshAccountQuotaState({
    ...fresh, fetchedAt: new Date(now.getTime() + 1_000),
  }, now), null);
});
