// Gemini via Antigravity CLI (`agy`): pure logic, covered by test/gemini-core.test.mjs.
//
// Limits: `agy -p "/usage" --output-format json` prints the user's quota without starting a turn or
// spending quota:
//   { status: "SUCCESS", command: { name: "usage", data: { groups: [
//       { name: "Gemini Models", buckets: [
//           { id: "gemini-weekly", name: "Weekly Limit Remaining", window: "weekly",
//             remaining_fraction: 1, reset_time: "2026-12-17T06:44:20Z" } ] } ] } } }
// Bucket ids seen so far: gemini-5h, gemini-weekly (Gemini models), 3p-5h, 3p-weekly (Claude/GPT models
// inside Antigravity). The Touch Bar shows the Gemini group only.
//
// Sessions: a working Antigravity session keeps ~/.gemini/antigravity-cli/conversations/<id>.db open.
// Its newest row in `steps` has a numeric status; while generating it is 8, while a tool runs it is 2,
// and 3 when done. Only those two "working" codes count as active; any other code is ignored.

const WINDOW_MINUTES = { '5h': 300, five_hour: 300, daily: 1440, weekly: 10080, monthly: 43200 };
export const GEMINI_WORKING_STATUSES = new Set([2, 8]);

function minutesFor(bucket) {
  const w = String(bucket?.window ?? '').toLowerCase();
  if (WINDOW_MINUTES[w]) return WINDOW_MINUTES[w];
  const id = String(bucket?.id ?? '').toLowerCase();
  if (/(^|-)5h$/.test(id)) return 300;
  if (/weekly$/.test(id)) return 10080;
  if (/daily$/.test(id)) return 1440;
  return null;
}

const label = (m) => (m === 300 ? '5h' : m === 10080 ? '7d' : m === 1440 ? '1d' : m === 43200 ? '30d' : '?');

// → { windows: [...] } in the same shape as the Claude and Codex windows, shortest window first.
export function normalizeAgyUsage(resp) {
  const groups = resp?.command?.data?.groups ?? [];
  const windows = [];
  for (const g of groups) {
    const isGemini = /gemini/i.test(g?.name ?? '') || (g?.buckets ?? []).some((b) => /^gemini-/.test(b?.id ?? ''));
    if (!isGemini) continue;
    for (const b of g.buckets ?? []) {
      if (b?.disabled || !Number.isFinite(Number(b?.remaining_fraction))) continue;
      const minutes = minutesFor(b);
      const remaining = Math.max(0, Math.min(100, Number(b.remaining_fraction) * 100));
      const t = Date.parse(b.reset_time ?? '');
      windows.push({
        id: `gemini:${b.id ?? minutes}`,
        label: label(minutes),
        minutes,
        scope: null,
        usedPercent: Math.round((100 - remaining) * 10) / 10,
        remainingPercent: Math.round(remaining * 10) / 10,
        resetsAt: Number.isNaN(t) ? null : new Date(t).toISOString(),
      });
    }
  }
  windows.sort((a, b) => (a.minutes ?? Infinity) - (b.minutes ?? Infinity));
  return { windows };
}

const NOT_SESSIONS = new Set(['acp', 'mcp', 'mic-serve', 'conversations', 'changelog', 'help', 'agent', 'agents',
  'install', 'update', 'plugin', '--help', '-h', '--version', '-v']);

// Is this `ps` command line an Antigravity CLI session (not a helper, and not a /usage or /quota check)?
export function isAntigravitySession(command) {
  const parts = String(command ?? '').trim().split(/\s+/);
  const exe = (parts[0] ?? '').split('/').pop();
  if (exe !== 'agy' && exe !== 'antigravity') return false;
  if (!/antigravity-cli|\/agy$|^agy$|^antigravity$/.test(parts[0])) return false; // not the Antigravity IDE app
  if (NOT_SESSIONS.has(parts[1] ?? '')) return false;
  return !/(^|\s)["']?\/(usage|quota|credits)\b/.test(parts.slice(1).join(' '));
}

// Open file paths of live sessions → conversation ids (from .../conversations/<id>.db).
export function conversationIds(openPaths) {
  const ids = new Set();
  for (const p of openPaths ?? []) {
    const m = String(p).match(/\/antigravity-cli\/conversations\/([0-9a-f-]{16,})\.db$/i);
    if (m) ids.add(m[1]);
  }
  return [...ids];
}

// Newest step status per open conversation → number of working (active) Gemini sessions.
export function countGeminiActive(latestStatuses) {
  return (latestStatuses ?? []).filter((s) => GEMINI_WORKING_STATUSES.has(Number(s))).length;
}
