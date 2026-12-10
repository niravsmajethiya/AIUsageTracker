// Did a Claude Code session end its last turn by asking the user something?
// Claude Code marks such a session "idle" (its turn is over), but it is really waiting for the user.
// Pure logic over transcript records (~/.claude/projects/<folder>/<sessionId>.jsonl, one JSON per line);
// covered by test/claude-ask-core.test.mjs.
//
// The last turn asks the user when, after the user's latest message:
//  - the Claude desktop app's wrap-up call carries a question (`ask`: shown as a question with buttons), or
//  - a question tool (AskUserQuestion) or plan approval (ExitPlanMode) is still unanswered, or
//  - the final assistant message ends with a question mark.

const ASK_TOOLS = new Set(['AskUserQuestion', 'ExitPlanMode']);

const blocks = (r) => (Array.isArray(r?.message?.content) ? r.message.content : []);

// A message the user (or the app on their behalf) sent: text, not just tool results.
function isUserMessage(r) {
  if (r?.type !== 'user' || r.isMeta) return false;
  const c = r.message?.content;
  if (typeof c === 'string') return c.trim().length > 0;
  return blocks(r).some((b) => b?.type === 'text' || b?.type === 'image');
}

// "Shall I go ahead?" / "...test-first?**" / "(yes/no)?" → true. Code blocks and trailing markup are ignored.
export function endsWithQuestion(text) {
  const t = String(text ?? '').replace(/```[\s\S]*?```/g, '').trim().replace(/[\s*_`"'”’)\]>]+$/u, '');
  return t.endsWith('?') || t.endsWith('？');
}

// records: transcript entries in order (the tail is enough). → { asking, why }
export function lastTurnAsksUser(records) {
  const list = records ?? [];
  let start = list.length;
  while (start > 0 && !isUserMessage(list[start - 1])) start--;
  const turn = list.slice(start);

  const answered = new Set();
  for (const r of turn) for (const b of blocks(r)) if (b?.type === 'tool_result' && b.tool_use_id) answered.add(b.tool_use_id);

  let finalText = null;
  for (const r of turn) {
    if (r?.type !== 'assistant') continue;
    for (const b of blocks(r)) {
      if (b?.type === 'tool_use') {
        const name = String(b.name ?? '');
        if (/(^|__)wrap_up$/.test(name) && typeof b.input?.ask === 'string' && b.input.ask.trim()) return { asking: true, why: 'wrap_up' };
        if (ASK_TOOLS.has(name) && !answered.has(b.id)) return { asking: true, why: 'ask_tool' };
      }
      if (b?.type === 'text' && b.text?.trim()) finalText = b.text;
    }
  }
  if (finalText != null && endsWithQuestion(finalText)) return { asking: true, why: 'question' };
  return { asking: false, why: null };
}

// Transcript tail (text from the end of a .jsonl file, possibly cut mid-line) → parsed records.
export function parseTail(text, { cut = true } = {}) {
  const lines = String(text ?? '').split('\n');
  if (cut) lines.shift(); // the first line may be partial
  const out = [];
  for (const l of lines) {
    if (!l.trim()) continue;
    try { out.push(JSON.parse(l)); } catch {}
  }
  return out;
}
