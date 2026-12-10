import test from 'node:test';
import assert from 'node:assert/strict';
import { lastTurnAsksUser, endsWithQuestion, parseTail } from '../lib/claude-ask-core.mjs';

const user = (text) => ({ type: 'user', message: { role: 'user', content: text } });
const userBlocks = (...content) => ({ type: 'user', message: { role: 'user', content } });
const toolResult = (id) => userBlocks({ type: 'tool_result', tool_use_id: id, content: 'ok' });
const say = (text) => ({ type: 'assistant', message: { role: 'assistant', content: [{ type: 'text', text }], stop_reason: 'end_turn' } });
const call = (id, name, input = {}) => ({ type: 'assistant', message: { role: 'assistant', content: [{ type: 'tool_use', id, name, input }] } });

test('desktop wrap-up with a question counts as waiting (blocked or not)', () => {
  const recs = [user('fix the login bug'), call('t1', 'Bash'), toolResult('t1'),
    call('t2', 'mcp__ccd_turn__wrap_up', { recap: 'Root cause confirmed.', ask: 'Go ahead and implement this fix test-first?', blocked: true }),
    toolResult('t2'), say('Root cause confirmed: ...')];
  assert.deepEqual(lastTurnAsksUser(recs), { asking: true, why: 'wrap_up' });
  recs[3] = call('t2', 'mcp__ccd_turn__wrap_up', { recap: 'r', ask: 'Want me to start investigating the bug now?' });
  assert.equal(lastTurnAsksUser(recs).asking, true);
});

test('wrap-up without a question, and a plain statement, do not count', () => {
  const recs = [user('push it'), call('t1', 'mcp__ccd_turn__wrap_up', { recap: 'Pushed, CI green.' }), toolResult('t1'), say('Pushed.')];
  assert.deepEqual(lastTurnAsksUser(recs), { asking: false, why: null });
});

test('the question is cleared once the user replies', () => {
  const recs = [user('a'), call('t1', 'mcp__ccd_turn__wrap_up', { ask: 'Build it?' }), toolResult('t1'), say('Ready.'),
    user('Build it'), say('Working on it.')];
  assert.equal(lastTurnAsksUser(recs).asking, false);
});

test('a turn ending in a question mark counts (Terminal sessions)', () => {
  assert.deepEqual(lastTurnAsksUser([user('hi'), say('I found two options.\n\nWhich one should I use?')]), { asking: true, why: 'question' });
  assert.equal(lastTurnAsksUser([user('hi'), say('Should I commit **now?**')]).asking, true);
  assert.equal(lastTurnAsksUser([user('hi'), say('Done. Is it "ok"?\n```js\nconst x = 1;\n```')]).asking, true);
  // Only the final text matters, not a question earlier in the turn.
  assert.equal(lastTurnAsksUser([user('hi'), say('Why did it fail?'), call('t1', 'Bash'), toolResult('t1'), say('Fixed it.')]).asking, false);
});

test('unanswered question tool or plan approval counts; answered does not', () => {
  assert.equal(lastTurnAsksUser([user('plan it'), call('q1', 'AskUserQuestion', { questions: [] })]).why, 'ask_tool');
  assert.equal(lastTurnAsksUser([user('plan it'), call('p1', 'ExitPlanMode', { plan: '...' })]).why, 'ask_tool');
  assert.equal(lastTurnAsksUser([user('plan it'), call('q1', 'AskUserQuestion'), toolResult('q1'), say('Going with A.')]).asking, false);
});

test('tool results and meta records are not user replies', () => {
  const recs = [user('go'), call('t1', 'mcp__ccd_turn__wrap_up', { ask: 'OK?' }), toolResult('t1'),
    { type: 'user', isMeta: true, message: { content: 'caveat' } }, say('Done.')];
  assert.equal(lastTurnAsksUser(recs).asking, true);
});

test('endsWithQuestion and parseTail', () => {
  assert.equal(endsWithQuestion('Ready to merge? '), true);
  assert.equal(endsWithQuestion('Use `foo?` here.'), false);
  assert.equal(endsWithQuestion(''), false);
  const recs = parseTail('{"partial\n{"type":"user","message":{"content":"x"}}\nnot json\n');
  assert.deepEqual(recs, [{ type: 'user', message: { content: 'x' } }]);
});
