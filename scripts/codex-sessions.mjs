#!/usr/bin/env node
// Codex + Gemini session counter, plus Claude sessions waiting on a question (LaunchAgent com.touchbarlayers.codex-sessions).
// Every 2 s:
//  - Codex: find running Codex sessions; if there are any, ask the local Codex app-server daemon
//    (WebSocket on its Unix socket) for loaded threads and their status.
//  - Gemini (Antigravity CLI): find running `agy` sessions, the conversation database each one holds
//    open, and the status of its newest step (generating or running a tool = active).
//  - Claude Code: a session whose turn ended with a question for the user is "idle" in
//    ~/.claude/sessions/<pid>.json; the end of its transcript shows it is really waiting (lib/claude-ask-core.mjs).
//    The app counts Claude's own busy/waiting statuses; this adds those idle-but-asking sessions to "waiting".
// Writes ~/Library/Caches/touchbar-layers/codex-sessions.json = { active, waiting, codex, gemini, updatedAt, error? }
// where active is Codex + Gemini and waiting is Codex + Claude sessions asking a question.
// Read-only: it never starts the daemon, sends prompts, or reads conversation content.
//   node codex-sessions.mjs          run forever
//   node codex-sessions.mjs --once   one pass, print the result
import { promises as fs, realpathSync } from 'node:fs';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { isCodexSession, parseEtime, countCodexSessions } from '../lib/codex-sessions-core.mjs';
import { isAntigravitySession, conversationIds, countGeminiActive } from '../lib/gemini-core.mjs';
import { lastTurnAsksUser, parseTail } from '../lib/claude-ask-core.mjs';

const run = promisify(execFile);
const HOME = os.homedir();
const SOCK = path.join(HOME, '.codex/app-server-control/app-server-control.sock');
const OUT_DIR = path.join(HOME, 'Library/Caches/touchbar-layers');
const OUT = path.join(OUT_DIR, 'codex-sessions.json');
const INTERVAL_MS = 2000;

const real = (p) => { try { return realpathSync(p); } catch { return p; } };

async function processList() {
  const { stdout } = await run('/bin/ps', ['-axo', 'pid=,etime=,command='], { maxBuffer: 8 << 20 });
  return stdout.split('\n').map((l) => l.trim().match(/^(\d+)\s+(\S+)\s+(.*)$/)).filter(Boolean);
}

async function codexProcesses(list) {
  const now = Date.now() / 1000;
  const procs = [];
  for (const m of list) {
    if (!isCodexSession(m[3])) continue;
    const el = parseEtime(m[2]);
    procs.push({ pid: +m[1], startedAt: el == null ? 0 : now - el });
  }
  if (!procs.length) return [];
  try {
    const { stdout: ls } = await run('/usr/sbin/lsof', ['-a', '-p', procs.map((p) => p.pid).join(','), '-d', 'cwd', '-Fn']);
    let pid = null;
    for (const l of ls.split('\n')) {
      if (l[0] === 'p') pid = +l.slice(1);
      else if (l[0] === 'n' && pid != null) { const p = procs.find((x) => x.pid === pid); if (p) p.cwd = real(l.slice(1)); }
    }
  } catch {}
  return procs.filter((p) => p.cwd);
}

// Minimal WebSocket client over a Unix socket (the daemon speaks JSON-RPC over WebSocket).
function wsSession(sockPath, timeoutMs = 5000) {
  return new Promise((resolve, reject) => {
    const s = net.connect(sockPath);
    const timer = setTimeout(() => { s.destroy(); reject(new Error('timeout')); }, timeoutMs);
    let buf = Buffer.alloc(0);
    let open = false;
    const waiters = new Map();
    let nextId = 1;
    const send = (obj) => {
      const data = Buffer.from(JSON.stringify(obj));
      const mask = crypto.randomBytes(4);
      const len = data.length;
      const head = len < 126 ? Buffer.from([0x81, 0x80 | len])
        : len < 65536 ? Buffer.concat([Buffer.from([0x81, 0x80 | 126]), Buffer.from([len >> 8, len & 255])])
        : (() => { const b = Buffer.alloc(10); b[0] = 0x81; b[1] = 0x80 | 127; b.writeBigUInt64BE(BigInt(len), 2); return b; })();
      const body = Buffer.from(data.map((b, i) => b ^ mask[i % 4]));
      s.write(Buffer.concat([head, mask, body]));
    };
    const call = (method, params) => new Promise((res, rej) => { const id = nextId++; waiters.set(id, { res, rej }); send({ method, id, params }); });
    const close = () => { clearTimeout(timer); s.destroy(); };
    s.on('error', (e) => { clearTimeout(timer); reject(e); });
    s.on('connect', () => {
      const key = crypto.randomBytes(16).toString('base64');
      s.write(`GET / HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: ${key}\r\nSec-WebSocket-Version: 13\r\n\r\n`);
    });
    s.on('data', (chunk) => {
      buf = Buffer.concat([buf, chunk]);
      if (!open) {
        const i = buf.indexOf('\r\n\r\n');
        if (i < 0) return;
        if (!/^HTTP\/1\.1 101/.test(buf.subarray(0, i).toString())) { close(); reject(new Error('handshake failed')); return; }
        buf = buf.subarray(i + 4); open = true; resolve({ call, notify: (method, params) => send({ method, params }), close });
      }
      for (;;) {
        if (buf.length < 2) return;
        let n = buf[1] & 0x7f; let off = 2;
        if (n === 126) { if (buf.length < 4) return; n = buf.readUInt16BE(2); off = 4; }
        else if (n === 127) { if (buf.length < 10) return; n = Number(buf.readBigUInt64BE(2)); off = 10; }
        if (buf.length < off + n) return;
        const op = buf[0] & 0x0f; const payload = buf.subarray(off, off + n); buf = buf.subarray(off + n);
        if (op !== 1) continue;
        let m; try { m = JSON.parse(payload.toString()); } catch { continue; }
        const w = m.id != null && waiters.get(m.id);
        if (w) { waiters.delete(m.id); m.error ? w.rej(new Error(m.error.message ?? 'rpc error')) : w.res(m.result); }
      }
    });
  });
}

async function loadedThreads() {
  const ws = await wsSession(SOCK);
  try {
    await ws.call('initialize', { clientInfo: { name: 'touchbar-ai-monitor', title: 'TouchBar AI Monitor', version: '0.1.0' } });
    ws.notify('initialized');
    const ids = (await ws.call('thread/loaded/list', {}))?.data ?? [];
    const threads = [];
    for (const id of ids) {
      const t = (await ws.call('thread/read', { threadId: id }))?.thread;
      if (t) threads.push({ cwd: real(t.cwd ?? t.environments?.[0]?.cwd ?? ''), updatedAt: t.updatedAt, status: t.status,
        threadSource: t.threadSource, ephemeral: t.ephemeral, parentThreadId: t.parentThreadId });
    }
    return threads;
  } finally { ws.close(); }
}

// Working Antigravity (Gemini) sessions: newest step status of each conversation a live `agy` holds open.
async function geminiActive(list) {
  const pids = list.filter((m) => isAntigravitySession(m[3])).map((m) => m[1]);
  if (!pids.length) return { active: 0, sessions: 0 };
  let paths = [];
  try {
    const { stdout } = await run('/usr/sbin/lsof', ['-a', '-p', pids.join(','), '-Fn'], { maxBuffer: 8 << 20 });
    paths = stdout.split('\n').filter((l) => l[0] === 'n').map((l) => l.slice(1));
  } catch (e) { paths = String(e.stdout ?? '').split('\n').filter((l) => l[0] === 'n').map((l) => l.slice(1)); }
  const statuses = [];
  for (const id of conversationIds(paths)) {
    const db = path.join(HOME, '.gemini/antigravity-cli/conversations', `${id}.db`);
    try {
      const { stdout } = await run('/usr/bin/sqlite3', ['-readonly', db, 'select status from steps order by idx desc limit 1;'], { timeout: 3000 });
      statuses.push(Number(stdout.trim()));
    } catch {}
  }
  return { active: countGeminiActive(statuses), sessions: pids.length };
}

// Idle Claude Code sessions whose last turn asked the user something.
const CLAUDE_DIR = path.join(HOME, '.claude');
const TAIL_BYTES = 1 << 20;
const transcriptPath = new Map();   // sessionId → transcript file
const askCache = new Map();         // file → { size, mtimeMs, asking }

async function findTranscript(sid) {
  const known = transcriptPath.get(sid);
  if (known) { try { await fs.access(known); return known; } catch { transcriptPath.delete(sid); } }
  const root = path.join(CLAUDE_DIR, 'projects');
  for (const d of await fs.readdir(root).catch(() => [])) {
    const f = path.join(root, d, `${sid}.jsonl`);
    try { await fs.access(f); transcriptPath.set(sid, f); return f; } catch {}
  }
  return null;
}

async function transcriptAsks(file) {
  const st = await fs.stat(file);
  const hit = askCache.get(file);
  if (hit && hit.size === st.size && hit.mtimeMs === st.mtimeMs) return hit.asking;
  const fh = await fs.open(file, 'r');
  try {
    const len = Math.min(st.size, TAIL_BYTES);
    const buf = Buffer.alloc(len);
    await fh.read(buf, 0, len, st.size - len);
    const { asking } = lastTurnAsksUser(parseTail(buf.toString('utf8'), { cut: len < st.size }));
    askCache.set(file, { size: st.size, mtimeMs: st.mtimeMs, asking });
    return asking;
  } finally { await fh.close(); }
}

async function claudeAsking() {
  const dir = path.join(CLAUDE_DIR, 'sessions');
  let asking = 0;
  for (const f of await fs.readdir(dir).catch(() => [])) {
    if (!f.endsWith('.json')) continue;
    let s; try { s = JSON.parse(await fs.readFile(path.join(dir, f), 'utf8')); } catch { continue; }
    if (s.status !== 'idle' || s.kind === 'daemon' || !s.sessionId || !s.pid) continue;
    try { process.kill(s.pid, 0); } catch (e) { if (e.code !== 'EPERM') continue; }
    const file = await findTranscript(s.sessionId);
    if (file && await transcriptAsks(file).catch(() => false)) asking++;
  }
  return asking;
}

async function pass() {
  const list = await processList();
  const procs = await codexProcesses(list);
  let codex = { active: 0, waiting: 0 };
  if (procs.length) {
    try { codex = countCodexSessions(await loadedThreads(), procs); }
    catch (e) { codex = { active: 0, waiting: 0, error: String(e.message ?? e) }; }
  }
  let gemini = { active: 0, sessions: 0 };
  try { gemini = await geminiActive(list); } catch (e) { gemini = { active: 0, sessions: 0, error: String(e.message ?? e) }; }
  let asking = 0;
  try { asking = await claudeAsking(); } catch (e) { codex.error ??= String(e.message ?? e); }
  const error = [codex.error, gemini.error].filter(Boolean).join('; ') || undefined;
  return {
    active: codex.active + gemini.active, waiting: codex.waiting + asking,
    claude: { asking },
    codex: { active: codex.active, waiting: codex.waiting, sessions: procs.length },
    gemini: { active: gemini.active, sessions: gemini.sessions },
    ...(error ? { error } : {}), updatedAt: new Date().toISOString(),
  };
}

let last = '';
async function write(r) {
  const key = `${r.active}/${r.waiting}/${r.error ?? ''}`;
  // Rewrite when counts change, and at least every 10 s so the app can tell the data is fresh.
  if (key === last && Date.now() - (write.at ?? 0) < 10000) return;
  last = key; write.at = Date.now();
  await fs.mkdir(OUT_DIR, { recursive: true });
  const tmp = `${OUT}.${process.pid}.tmp`;
  await fs.writeFile(tmp, JSON.stringify(r), { mode: 0o600 });
  await fs.rename(tmp, OUT);
}

if (process.argv.includes('--once')) {
  console.log(JSON.stringify(await pass()));
} else {
  for (;;) {
    try { await write(await pass()); } catch (e) { console.error(new Date().toISOString(), e.message ?? e); }
    await new Promise((r) => setTimeout(r, INTERVAL_MS));
  }
}
