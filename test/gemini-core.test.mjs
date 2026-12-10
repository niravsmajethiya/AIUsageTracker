import test from 'node:test';
import assert from 'node:assert/strict';
import { normalizeAgyUsage, isAntigravitySession, conversationIds, countGeminiActive } from '../lib/gemini-core.mjs';

const usage = (groups) => ({ status: 'SUCCESS', command: { name: 'usage', data: { groups } } });

test('normalizeAgyUsage: weekly-only Gemini plan', () => {
  const { windows } = normalizeAgyUsage(usage([
    { name: 'Gemini Models', buckets: [{ id: 'gemini-weekly', window: 'weekly', remaining_fraction: 1, reset_time: '2026-12-17T06:44:20Z' }] },
  ]));
  assert.deepEqual(windows, [{ id: 'gemini:gemini-weekly', label: '7d', minutes: 10080, scope: null, usedPercent: 0, remainingPercent: 100, resetsAt: '2026-12-17T06:44:20.000Z' }]);
});

test('normalizeAgyUsage: 5h + weekly, shortest first; third-party group and disabled buckets skipped', () => {
  const { windows } = normalizeAgyUsage(usage([
    { name: 'Claude and GPT Models', buckets: [{ id: '3p-5h', window: '5h', remaining_fraction: 0.1, reset_time: '2026-12-10T10:00:00Z' }] },
    { name: 'Gemini Models', buckets: [
      { id: 'gemini-weekly', window: 'weekly', remaining_fraction: 0.62, reset_time: '2026-12-17T00:00:00Z' },
      { id: 'gemini-5h', remaining_fraction: 0.875, reset_time: '2026-12-10T09:00:00Z' },
      { id: 'gemini-daily', window: 'daily', remaining_fraction: 0.5, disabled: true },
    ] },
  ]));
  assert.deepEqual(windows.map((w) => [w.label, w.remainingPercent]), [['5h', 87.5], ['7d', 62]]);
});

test('normalizeAgyUsage: errors and empty answers give no windows', () => {
  assert.deepEqual(normalizeAgyUsage({ status: 'ERROR' }).windows, []);
  assert.deepEqual(normalizeAgyUsage(null).windows, []);
});

test('isAntigravitySession', () => {
  assert.equal(isAntigravitySession('/opt/homebrew/Caskroom/antigravity-cli/1.5.27,612/antigravity'), true);
  assert.equal(isAntigravitySession('/opt/homebrew/bin/agy -i fix the tests'), true);
  assert.equal(isAntigravitySession('agy -p "refactor this"'), true);
  assert.equal(isAntigravitySession('/opt/homebrew/bin/agy -p /usage --output-format json'), false);
  assert.equal(isAntigravitySession('agy -p "/quota"'), false);
  assert.equal(isAntigravitySession('/opt/homebrew/bin/agy acp'), false);
  assert.equal(isAntigravitySession('/Applications/Antigravity.app/Contents/MacOS/Antigravity'), false);
  assert.equal(isAntigravitySession('/bin/zsh -c agy'), false);
});

test('conversationIds picks the conversation databases only', () => {
  const ids = conversationIds([
    '/Users/x/.gemini/antigravity-cli/conversations/583e0a7b-b313-493f-a5d1-1f96e0d28586.db',
    '/Users/x/.gemini/antigravity-cli/conversations/583e0a7b-b313-493f-a5d1-1f96e0d28586.db-wal',
    '/Users/x/.gemini/antigravity-cli/conversation_summaries.db',
    '/Users/x/.gemini/antigravity-cli/presence/583e0a7b-b313-493f-a5d1-1f96e0d28586.lock',
  ]);
  assert.deepEqual(ids, ['583e0a7b-b313-493f-a5d1-1f96e0d28586']);
});

test('countGeminiActive counts generating (8) and tool-running (2) only', () => {
  assert.equal(countGeminiActive([8, 2, 3, null, 99]), 2);
  assert.equal(countGeminiActive([]), 0);
});
