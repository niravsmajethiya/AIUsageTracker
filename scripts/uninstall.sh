#!/bin/bash
# Fully removes aiusagetracker. Restores the original Touch Bar settings and removes everything install.sh installed.
#
#   ./scripts/uninstall.sh --dry-run   only show what would be done
#   ./scripts/uninstall.sh             run it
#
# Leaves alone: Node.js (~/.local/node), the Claude Code login, the Location Services permission in System Settings
# (revoke it manually under Privacy & Security → Location Services), and the project folder.
set -uo pipefail

DRY=0; [ "${1:-}" = "--dry-run" ] && DRY=1
SUPPORT="$HOME/Library/Application Support/aiusagetracker"
UIDN="$(id -u)"
do_() { if [ $DRY = 1 ]; then printf '  [dry run] %s\n' "$*"; else eval "$@"; fi; }
say() { printf '• %s\n' "$*"; }

say "stopping background processes"
for a in app claude-probe codex-sessions quota; do
  for id in aiusagetracker ailimits aiintouchbar touchbarlayers; do   # all but the first: earlier names
    do_ "launchctl bootout gui/$UIDN/com.$id.$a 2>/dev/null || true"
    do_ "rm -f '$HOME/Library/LaunchAgents/com.$id.$a.plist'"
  done
done

BK="$SUPPORT/backup/touchbar.agent.plist"
# The installer saves this backup before its first Touch Bar change. No backup: a Mac without a Touch Bar,
# where nothing was changed, so there is nothing to restore.
if [ -f "$BK" ]; then
say "restoring the standard Touch Bar and Fn settings"
DRYFLAG=$DRY BK="$BK" /usr/bin/python3 -I - <<'PY'
# Restore exactly what was there before install: if a key existed, write it back; if it didn't, delete it.
import os, plistlib, subprocess
dry = os.environ['DRYFLAG'] == '1'; bk = os.environ['BK']
d = plistlib.load(open(bk, 'rb'))
def run(*cmd):
    print(('  [dry run] ' if dry else '  ') + ' '.join(cmd))
    if not dry: subprocess.run(cmd, stderr=subprocess.DEVNULL)
for key in ('PresentationModeGlobal', 'PresentationModeFnModes'):
    if key not in d:
        run('defaults', 'delete', 'com.apple.touchbar.agent', key)
    elif isinstance(d[key], dict):
        run('defaults', 'delete', 'com.apple.touchbar.agent', key)
        run('defaults', 'write', 'com.apple.touchbar.agent', key, '-dict', *[x for kv in d[key].items() for x in kv])
    else:
        run('defaults', 'write', 'com.apple.touchbar.agent', key, str(d[key]))
PY
fi

say "removing Fn menu buttons"
TITLES=()
for wf in "$HOME/Library/Services"/*.workflow; do
  [ -e "$wf" ] || continue
  if grep -qE "(aiusagetracker/bin/aiusage|ailimits/bin/ailimits|aiintouchbar/bin/aitb|touchbar-layers/bin/tbl)-switch.sh" "$wf/Contents/document.wflow" 2>/dev/null; then
    TITLES+=("$(/usr/bin/plutil -extract NSServices.0.NSMenuItem.default raw "$wf/Contents/Info.plist" 2>/dev/null)")
    do_ "rm -rf '$wf'"
  fi
done
# Button entries in the macOS Services list: only the exact titles of our buttons (current ones and those listed in quick-actions.json).
DRYFLAG=$DRY MANIFEST="$SUPPORT/quick-actions.json" /usr/bin/python3 -I - ${TITLES[@]+"${TITLES[@]}"} <<'PY'
import os, plistlib, subprocess, sys
import json
titles = set(t for t in sys.argv[1:] if t)
try: titles |= set(json.load(open(os.environ['MANIFEST'])).get('titles', []))
except Exception: pass
raw = subprocess.run(['defaults', 'export', 'pbs', '-'], capture_output=True).stdout
d = plistlib.loads(raw); st = d.get('NSServicesStatus', {})
mid = lambda k: k[len('(null) - '):-len(' - runWorkflowAsService')]
gone = [k for k in st if k.startswith('(null) - ') and k.endswith(' - runWorkflowAsService') and mid(k) in titles]
if os.environ.get('DRYFLAG') == '1':
    print('  [dry run] Services list entries to remove:', len(gone))
else:
    for k in gone: del st[k]
    subprocess.run(['defaults', 'import', 'pbs', '-'], input=plistlib.dumps(d), check=True)
    print('  Services list entries removed:', len(gone))
PY
do_ "/System/Library/CoreServices/pbs -flush"
do_ "killall ControlStrip 2>/dev/null || true"

say "Claude Code status line and the claude command"
# With AIUSAGE_CHAIN_STATUSLINE=1 the user's own status line command was saved: put it back instead of removing.
ORIG="$SUPPORT/statusline-original.txt"
do_ "ORIG='$ORIG' /usr/bin/python3 -I -c \"import json,os;p=os.path.expanduser('~/.claude/settings.json');d=json.load(open(p)) if os.path.exists(p) else {};c=(d.get('statusLine') or {}).get('command','');o=os.environ['ORIG'];orig=open(o).read() if os.path.exists(o) else '';(d.__setitem__('statusLine',{'type':'command','command':orig}) if orig else d.pop('statusLine',None),json.dump(d,open(p,'w'),indent=2)) if any(n in c for n in ('aiusagetracker','ailimits','aiintouchbar','touchbar-layers')) else None\""
# Marker found in every version of our claude wrapper (scripts/claude-cli.sh), never in the real Claude binary.
CL_MARKER='bin="$HOME/Library/Application Support/Claude/claude-code-fixed/'
CL="$HOME/.local/bin/claude"
grep -qF "$CL_MARKER" "$CL" 2>/dev/null && do_ "rm -f '$CL'"

say "removing the app, settings, cache and logs"
do_ "rm -rf '$SUPPORT' '$HOME/Library/Caches/aiusagetracker' '$HOME/Library/Application Support/touchbar-layers' '$HOME/Library/Caches/touchbar-layers' '$HOME/Library/Application Support/aiintouchbar' '$HOME/Library/Caches/aiintouchbar' '$HOME/Library/Application Support/ailimits' '$HOME/Library/Caches/ailimits'"
do_ "rm -f '$HOME'/Library/Logs/aiusagetracker-*.log '$HOME'/Library/Logs/touchbar-layers-*.log '$HOME'/Library/Logs/aiintouchbar-*.log '$HOME'/Library/Logs/ailimits-*.log"

[ $DRY = 1 ] && say "this was a dry run, nothing was changed" || say "done: aiusagetracker removed, the Touch Bar works as before"
