#!/bin/bash
# Installs aiusagetracker. Safe to re-run: updates files and keeps the checkboxes in System Settings
# as long as the Fn button titles haven't changed.
#
#   ./scripts/install.sh                    install or update (leaves your profiles.json layout alone)
#   ./scripts/install.sh --reset-profiles   also restore the default layout from config/
#
# What gets installed (all inside the user's home folder only):
#   ~/Library/Application Support/aiusagetracker/   app, working copy of the collector, settings, backup of the Fn settings
#   ~/Library/LaunchAgents/com.aiusagetracker.*.plist   launch at login: app, collector, Claude check
#   ~/Library/Services/<Fn buttons>.workflow           Fn menu Quick Actions
#   ~/.local/bin/claude                                 command for the Claude Code bundled in the Claude app
#   ~/.claude/settings.json → statusLine                Claude Code status line (remaining limits)
# Undo: ./scripts/uninstall.sh
set -euo pipefail
ARGS=("$@")

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SUPPORT="$HOME/Library/Application Support/aiusagetracker"
RUNTIME="$SUPPORT/runtime"
APP="$SUPPORT/AIUsageTracker.app"
AGENTS="$HOME/Library/LaunchAgents"
# Node.js: AIUSAGE_NODE, then the usual install locations, then PATH.
NODE="${AIUSAGE_NODE:-}"
if [ -z "$NODE" ]; then
  for c in "$HOME/.local/node/bin/node" /opt/homebrew/bin/node /usr/local/bin/node; do [ -x "$c" ] && { NODE="$c"; break; }; done
fi
[ -n "$NODE" ] || NODE="$(command -v node || true)"
# A prebuilt release app (prebuilt/) is installed without building; otherwise build from source.
PREBUILT="$ROOT/prebuilt/AIUsageTracker.app"
UIDN="$(id -u)"
say() { printf '• %s\n' "$*"; }

[ -n "$NODE" ] && [ -x "$NODE" ] || { echo "Node.js 18+ not found. Install Node (for example, from nodejs.org) or set its path in AIUSAGE_NODE." >&2; exit 1; }
[ -x /usr/bin/python3 ] || { echo "/usr/bin/python3 not found (it comes with the Xcode Command Line Tools)." >&2; exit 1; }
[ -d "$PREBUILT" ] || command -v swiftc >/dev/null || { echo "swiftc not found (Xcode or the Command Line Tools are required)." >&2; exit 1; }

# 0. Earlier names of the project: touchbar-layers (com.touchbarlayers.*, TouchBarLayers.app) and
#    aiintouchbar / ailimits (com.aiintouchbar.*, com.ailimits.*). Stop their background processes and carry
#    settings, layout, Fn backup and cached data over to the current name.
MIGRATED=0
for old in "touchbar-layers touchbarlayers TouchBarLayers tbl" "aiintouchbar aiintouchbar AIinTouchBar aitb" "ailimits ailimits AILimits ailimits"; do
  set -- $old; ODIR=$1; OID=$2; OAPP=$3; OSW=$4
  OLD_SUPPORT="$HOME/Library/Application Support/$ODIR"
  OLD_CACHE="$HOME/Library/Caches/$ODIR"
  [ -d "$OLD_SUPPORT" ] || ls "$AGENTS"/com.$OID.*.plist >/dev/null 2>&1 || continue
  say "moving the earlier install ($ODIR) to aiusagetracker"
  for a in app quota codex-sessions claude-probe; do
    launchctl bootout "gui/$UIDN/com.$OID.$a" 2>/dev/null || true
    rm -f "$AGENTS/com.$OID.$a.plist"
  done
  pkill -f "$OAPP.app/Contents/" 2>/dev/null || true
  if [ -d "$OLD_SUPPORT" ]; then
    rm -rf "$OLD_SUPPORT/$OAPP.app" "$OLD_SUPPORT/runtime" "$OLD_SUPPORT/bin/$OSW-switch.sh"
    mkdir -p "$SUPPORT"
    for f in "$OLD_SUPPORT"/* "$OLD_SUPPORT"/.[!.]*; do
      [ -e "$f" ] || continue
      [ -e "$SUPPORT/$(basename "$f")" ] || mv "$f" "$SUPPORT/"
    done
    rm -rf "$OLD_SUPPORT"
  fi
  if [ -d "$OLD_CACHE" ] && [ ! -d "$HOME/Library/Caches/aiusagetracker" ]; then mv "$OLD_CACHE" "$HOME/Library/Caches/aiusagetracker"; fi
  rm -rf "$OLD_CACHE"
  rm -f "$HOME"/Library/Logs/$ODIR-*.log
  MIGRATED=1
done
set -- "${ARGS[@]+"${ARGS[@]}"}"

mkdir -p "$SUPPORT/bin" "$SUPPORT/backup" "$SUPPORT/probe" "$AGENTS" "$HOME/Library/Logs"

# 1. App.
if [ -d "$PREBUILT" ]; then
  say "app: using the prebuilt release"
  rm -rf "$APP.new" && cp -R "$PREBUILT" "$APP.new"
else
  say "building the app"
  "$ROOT/scripts/build-app.sh" >/dev/null
  rm -rf "$APP.new" && cp -R "$ROOT/build/AIUsageTracker.app" "$APP.new"
fi

# 2. Touch Bar or not. Only MacBook Pros from 2016-2022 have one; elsewhere the menu bar and the widget
#    work as usual and nothing of the Touch Bar is touched (override: settings.json "touchBar", AIUSAGE_TOUCHBAR=on|off).
if "$APP.new/Contents/MacOS/AIUsageTracker" --has-touch-bar >/dev/null 2>&1; then
  HAS_TB=1
  # Back up the standard Fn settings once, before the first change.
  BK="$SUPPORT/backup/touchbar.agent.plist"
  if [ ! -f "$BK" ]; then
    defaults export com.apple.touchbar.agent "$BK" 2>/dev/null || /usr/bin/python3 -I -c "import plistlib;plistlib.dump({},open('$BK','wb'))"
    say "saved the original Touch Bar settings"
  fi
else
  HAS_TB=0
  say "no Touch Bar on this Mac: installing the menu bar limits and the Notification Centre widget only"
fi

# 3. Working copy of the collector and scripts (the project folder can be moved after install).
say "copying files"
rm -rf "$RUNTIME.new" && mkdir -p "$RUNTIME.new/scripts" "$RUNTIME.new/config"
cp -R "$ROOT/ai-quota.mjs" "$ROOT/lib" "$RUNTIME.new/"
cp "$ROOT/config/settings.json" "$ROOT/config/profiles.json" "$RUNTIME.new/config/"
cp "$ROOT"/scripts/{claude-probe.py,claude-statusline.mjs,claude-cli.sh,codex-sessions.mjs,aiusage-switch.sh,make-quick-actions.mjs} "$RUNTIME.new/scripts/"
cp "$ROOT/scripts/claude-statusline.mjs" "$ROOT/scripts/statusline-chain.sh" "$SUPPORT/bin/"
[ -f "$SUPPORT/settings.json" ] || cp "$ROOT/config/settings.json" "$SUPPORT/settings.json"

# 4. Stop the old agents, replace the files, start them again.
#    If something fails later, the agents still come back up (trap) so the Touch Bar / menu bar isn't left without the app.
# Which agents to start. The Claude check is enabled only if the Claude Code status line is ours (see step 6).
AGENT_LIST="quota app codex-sessions"
start_agents() {
  for a in $AGENT_LIST; do
    launchctl bootstrap "gui/$UIDN" "$AGENTS/com.aiusagetracker.$a.plist" 2>/dev/null || true
  done
}
# Check that the agents are actually running; otherwise report an error and exit non-zero.
verify_agents() {
  local bad=""
  for a in $AGENT_LIST; do launchctl print "gui/$UIDN/com.aiusagetracker.$a" >/dev/null 2>&1 || bad="$bad $a"; done
  if [ -n "$bad" ]; then
    echo "Error: background processes failed to start:$bad. Logs: ~/Library/Logs/aiusagetracker-*.log" >&2
    return 1
  fi
}
trap 'echo "Install failed, restoring background processes" >&2; start_agents' ERR
AGENT_LIST="quota app codex-sessions claude-probe"  # if something fails before step 6, bring back what was running
for a in app quota codex-sessions claude-probe; do launchctl bootout "gui/$UIDN/com.aiusagetracker.$a" 2>/dev/null || true; done
rm -rf "$APP" "$RUNTIME"; mv "$APP.new" "$APP"; mv "$RUNTIME.new" "$RUNTIME"
# A widget already on screen keeps running the old build: stop it, macOS starts the new one.
pkill -f "AIUsageTracker.app/Contents/PlugIns/LimitsWidget.appex" 2>/dev/null || true

render() { sed -e "s#__NODE__#$NODE#g" -e "s#__DIR__#$RUNTIME#g" -e "s#__APP__#$APP#g" -e "s#__HOME__#$HOME#g" "$1" > "$2"; }
for a in app quota codex-sessions claude-probe; do render "$ROOT/com.aiusagetracker.$a.plist" "$AGENTS/com.aiusagetracker.$a.plist"; done

# 5. Fn menu buttons (identical existing ones are left alone, so their checkboxes are kept).
if [ "$HAS_TB" = 1 ]; then
  say "Fn menu buttons"
  "$NODE" "$RUNTIME/scripts/make-quick-actions.mjs" "$@"
else
  # No Fn buttons without a Touch Bar (and remove any an earlier install made), but the layout is still
  # needed: the menu bar and the widget show the providers of its AI layer.
  [ -f "$SUPPORT/profiles.json" ] && [ "${1:-}" != "--reset-profiles" ] || cp "$ROOT/config/profiles.json" "$SUPPORT/profiles.json"
  "$NODE" "$RUNTIME/scripts/make-quick-actions.mjs" --remove >/dev/null
fi

# 6. The claude command and the Claude Code status line.
# Marker found in every version of our claude wrapper (scripts/claude-cli.sh), never in the real Claude binary.
CL_MARKER='bin="$HOME/Library/Application Support/Claude/claude-code-fixed/'
CL="$HOME/.local/bin/claude"
if [ ! -e "$CL" ] || grep -qF -e "aiusagetracker" -e "ailimits" -e "aiintouchbar" -e "touchbar-layers" -e "$CL_MARKER" "$CL" 2>/dev/null; then
  mkdir -p "$HOME/.local/bin"; cp "$ROOT/scripts/claude-cli.sh" "$CL"; chmod +x "$CL"
fi
# Optional step: if the Claude Code settings are broken or the status line belongs to something else, Claude limits
# are not collected and the background check stays off (otherwise it would waste usage for nothing).
AGENT_LIST="quota app codex-sessions"
set +e
/usr/bin/python3 -I - "$NODE" "$SUPPORT/bin/claude-statusline.mjs" "$SUPPORT/bin/statusline-chain.sh" "$SUPPORT/statusline-original.txt" <<'PY'
import json, os, sys, shutil
node, mjs, chain_sh, orig_file = sys.argv[1:5]
p = os.path.expanduser('~/.claude/settings.json')
d = json.load(open(p)) if os.path.exists(p) else {}
cmd = f'"{node}" "{mjs}"'
chain_cmd = f'/bin/bash "{chain_sh}" "{node}"'
cur = (d.get('statusLine') or {}).get('command', '')

def save(c):
    if os.path.exists(p) and not os.path.exists(p + '.aiusage-backup'): shutil.copy(p, p + '.aiusage-backup')
    os.makedirs(os.path.dirname(p), exist_ok=True)
    d['statusLine'] = {'type': 'command', 'command': c}
    json.dump(d, open(p, 'w'), indent=2)

if not cur:
    save(cmd); print('• Claude Code status line connected')
elif cur in (cmd, chain_cmd):
    pass
elif any(n in cur for n in ('aiusagetracker', 'ailimits', 'aiintouchbar', 'touchbar-layers')):   # ours, maybe with paths from an old name
    if os.path.exists(orig_file):
        save(chain_cmd)  # our wrapper with updated paths
    elif cur.startswith('"') and cur.endswith('claude-statusline.mjs"'):
        save(cmd)        # our plain command with old paths
    elif any(f'/{n}/' in cur for n in ('touchbar-layers', 'aiintouchbar', 'ailimits')):
        new = cur
        for n in ('touchbar-layers', 'aiintouchbar', 'ailimits'): new = new.replace(f'/{n}/', '/aiusagetracker/')
        save(new)   # custom setup: only re-point the folder
        print('• Claude Code status line (custom setup): updated the path to the renamed aiusagetracker folder')
    else:
        print('• Claude Code status line already feeds aiusagetracker (custom setup): left as is')
elif os.environ.get('AIUSAGE_CHAIN_STATUSLINE') == '1':
    open(orig_file, 'w').write(cur)
    save(chain_cmd)
    print('• Claude Code status line: your command keeps working and now also feeds the Touch Bar')
else:
    print('• Claude Code status line is already used by another command: leaving it alone, the Claude tile will be empty')
    print('  (to keep it and still show Claude limits, rerun with AIUSAGE_CHAIN_STATUSLINE=1)')
    sys.exit(3)
PY
CLAUDE_RC=$?
set -e
case $CLAUDE_RC in
  0) AGENT_LIST="quota app codex-sessions claude-probe" ;;
  3) rm -f "$AGENTS/com.aiusagetracker.claude-probe.plist" ;;
  *) rm -f "$AGENTS/com.aiusagetracker.claude-probe.plist"
     say "could not connect the Claude Code status line (check ~/.claude/settings.json); Claude check disabled, everything else installed" ;;
esac

# 7. Start.
trap - ERR
start_agents
verify_agents || exit 1
if [ "$HAS_TB" = 1 ]; then
  say "done. If new Fn buttons appeared, turn them on: System Settings → General → Login Items & Extensions → Extensions → Quick Actions → Touch Bar."
else
  say "done. Limits are in the menu bar; add the widget from Notification Centre → Edit Widgets → AIUsageTracker."
fi
if [ "$MIGRATED" = 1 ]; then
  say "renamed to aiusagetracker. Claude Code trusts folders by path, so trust the moved Claude check folder once:"
  echo "    cd ~/Library/Application\\ Support/aiusagetracker/probe && claude    (answer Yes to trust, then /exit)"
  say "a widget you had placed belongs to the old name: add it again from Edit Widgets."
fi
