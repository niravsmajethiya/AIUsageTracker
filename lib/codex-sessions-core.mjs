// Codex sessions: pure logic, covered by test/codex-sessions-core.test.mjs.
//
// Codex runs a shared app-server daemon that knows every loaded thread's status:
//   { type: "active", activeFlags: ["waitingOnApproval" | "waitingOnUserInput", ...] } | { type: "idle" } | ...
// The daemon keeps a thread loaded (and "waiting") even after the Terminal session that owned it has
// been closed, so its list alone over-counts. We therefore count only threads that belong to a
// Codex process that is still running: same working folder, and updated since that process started.

const NOT_SESSIONS = new Set(['app-server', 'login', 'logout', 'mcp-server', 'mcp', 'completion', 'proxy',
  'exec-server', 'help', '--help', '-h', '--version', '-V', 'features', 'debug', 'apply', 'cloud']);

// Is this `ps` command line an interactive or exec Codex session (not the daemon or a helper)?
export function isCodexSession(command) {
  const parts = String(command ?? '').trim().split(/\s+/);
  if (!parts[0] || parts[0].split('/').pop() !== 'codex') return false;
  if (parts[0].includes('/app-server-daemon/')) return false;
  return !NOT_SESSIONS.has(parts[1] ?? '');
}

// macOS `ps -o etime`: [[dd-]hh:]mm:ss → seconds.
export function parseEtime(s) {
  const m = String(s ?? '').trim().match(/^(?:(\d+)-)?(?:(\d+):)?(\d+):(\d+)$/);
  if (!m) return null;
  const [, d = 0, h = 0, mi, se] = m;
  return ((+d * 24 + +h) * 60 + +mi) * 60 + +se;
}

// threads: [{ cwd, updatedAt (unix s), status, threadSource?, ephemeral?, parentThreadId? }]
// procs:   [{ pid, cwd, startedAt (unix s) }]
export function countCodexSessions(threads, procs, slackSec = 5) {
  const pool = (threads ?? [])
    .filter((t) => t && t.cwd && !t.ephemeral && !t.parentThreadId && (t.threadSource ?? 'user') === 'user')
    .sort((a, b) => (b.updatedAt ?? 0) - (a.updatedAt ?? 0));
  const used = new Set();
  let active = 0;
  let waiting = 0;
  for (const p of procs ?? []) {
    const t = pool.find((x) => !used.has(x) && x.cwd === p.cwd && (x.updatedAt ?? 0) >= (p.startedAt ?? 0) - slackSec);
    if (!t) continue; // session open but nothing sent yet: idle
    used.add(t);
    if (t.status?.type !== 'active') continue;
    const flags = t.status.activeFlags ?? [];
    if (flags.includes('waitingOnApproval') || flags.includes('waitingOnUserInput')) waiting += 1;
    else active += 1;
  }
  return { active, waiting };
}
