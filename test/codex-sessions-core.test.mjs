import test from 'node:test';
import assert from 'node:assert/strict';
import { isCodexSession, parseEtime, countCodexSessions } from '../lib/codex-sessions-core.mjs';

test('isCodexSession: interactive and exec sessions count, daemon and helpers do not', () => {
  assert.equal(isCodexSession('/opt/homebrew/bin/codex'), true);
  assert.equal(isCodexSession('codex --ask-for-approval on-request fix the bug'), true);
  assert.equal(isCodexSession('/usr/local/bin/codex exec "run tests"'), true);
  assert.equal(isCodexSession('/Users/x/.codex/packages/app-server-daemon/releases/1/bin/codex app-server --listen unix://'), false);
  assert.equal(isCodexSession('/opt/homebrew/bin/codex app-server proxy'), false);
  assert.equal(isCodexSession('codex login'), false);
  assert.equal(isCodexSession('/bin/zsh -c codex'), false);
  assert.equal(isCodexSession('/opt/homebrew/bin/codex-exec-server'), false);
});

test('parseEtime handles macOS ps formats', () => {
  assert.equal(parseEtime('00:05'), 5);
  assert.equal(parseEtime('12:34'), 754);
  assert.equal(parseEtime('01:00:00'), 3600);
  assert.equal(parseEtime('2-03:04:05'), 2 * 86400 + 3 * 3600 + 4 * 60 + 5);
  assert.equal(parseEtime('bogus'), null);
});

const waitingStatus = { type: 'active', activeFlags: ['waitingOnApproval'] };
const busyStatus = { type: 'active', activeFlags: [] };

test('stale waiting threads without a live process are ignored', () => {
  const threads = [{ cwd: '/w', updatedAt: 100, status: waitingStatus }];
  assert.deepEqual(countCodexSessions(threads, []), { active: 0, waiting: 0 });
  // A new session in the same folder started after the stale thread's last update: not matched.
  assert.deepEqual(countCodexSessions(threads, [{ pid: 1, cwd: '/w', startedAt: 500 }]), { active: 0, waiting: 0 });
});

test('live process picks its newest thread in the same folder', () => {
  const threads = [
    { cwd: '/w', updatedAt: 100, status: waitingStatus },   // stale
    { cwd: '/w', updatedAt: 510, status: waitingStatus },   // this session, waiting
    { cwd: '/other', updatedAt: 520, status: busyStatus },  // no process there
  ];
  assert.deepEqual(countCodexSessions(threads, [{ pid: 1, cwd: '/w', startedAt: 500 }]), { active: 0, waiting: 1 });
});

test('two sessions in one folder get one thread each; idle and helper threads are not counted', () => {
  const threads = [
    { cwd: '/w', updatedAt: 610, status: busyStatus },
    { cwd: '/w', updatedAt: 605, status: { type: 'active', activeFlags: ['waitingOnUserInput'] } },
    { cwd: '/w', updatedAt: 620, status: busyStatus, ephemeral: true },
    { cwd: '/w', updatedAt: 630, status: busyStatus, parentThreadId: 'x' },
    { cwd: '/v', updatedAt: 640, status: { type: 'idle' } },
  ];
  const procs = [{ pid: 1, cwd: '/w', startedAt: 600 }, { pid: 2, cwd: '/w', startedAt: 600 }, { pid: 3, cwd: '/v', startedAt: 600 }];
  assert.deepEqual(countCodexSessions(threads, procs), { active: 1, waiting: 1 });
});
