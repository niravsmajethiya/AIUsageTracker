---
name: install-aiusagetracker
description: Install, update, check or uninstall AIUsageTracker on this Mac — Claude, Codex and Gemini usage limits plus active / waiting-for-approval session counts in the menu bar, a Notification Centre widget and (on MacBook Pros that have one) the Touch Bar. Works on any Mac with macOS 12+. Use when the user asks to install or set up this repo, the AI usage / limits monitor, or to fix a menu bar, widget or Touch Bar value that shows N/A, a grey "~" value, or wrong counts.
---

# Install AIUsageTracker

You are setting this project up on the user's Mac from the repository root (the folder that contains
`scripts/install.sh`). Work through the steps in order, tell the user what each step found, and stop to ask
whenever a step below says so. Never type passwords, never answer Claude Code's folder-trust prompt for
the user, and never edit `~/.claude/settings.json` by hand: the installer does that.

## 1. Check the Mac

Run these and report the results in one short list:

```bash
sw_vers -productVersion          # needs 12.0 or newer
uname -m                         # arm64 = Apple Silicon (M1–M4…), x86_64 = Intel; both are supported
ioreg -l -w0 | grep -qE 'TouchBarUserDevice|dispdfr|Touch Bar (Display|Backlight)' && echo "Touch Bar: yes" || echo "Touch Bar: no (menu bar + widget only)"
xcode-select -p && swiftc --version 2>&1 | head -1
/usr/bin/python3 --version
for n in "$AIUSAGE_NODE" "$HOME/.local/node/bin/node" /opt/homebrew/bin/node /usr/local/bin/node "$(command -v node)"; do [ -x "$n" ] && { echo "node: $n $("$n" --version)"; break; }; done
ls -d /Applications/Claude.app /Applications/ChatGPT.app 2>/dev/null; command -v codex && codex login status
command -v agy || ls /opt/homebrew/bin/agy /usr/local/bin/agy 2>/dev/null
```

**No Touch Bar** (MacBook Air, iMac, Mac mini, newer MacBook Pros) is fine: carry on. The installer notices it
and installs only the menu bar limits and the Notification Centre widget. It leaves the Touch Bar settings
alone and creates no Fn buttons. Skip the Touch Bar parts of steps 4 and 5.

Stop and tell the user what is missing if any of these fail:

- **macOS older than 12:** not supported.
- **No Command Line Tools (`xcode-select -p` fails or there is no `swiftc`):** ask the user to run
  `xcode-select --install`, finish the installer window, then tell you to continue. It opens a GUI dialog,
  so do not try to complete it yourself.
- **No Node.js 18+:** ask before installing anything. With Homebrew: `brew install node`. Otherwise point
  them to https://nodejs.org. If Node is somewhere unusual, set `AIUSAGE_NODE=/path/to/node` when running the
  installer.
- **No Claude app:** the Claude tiles need the Claude desktop app (or Claude Code) and a Pro, Max, Team or
  Enterprise subscription.
- **No Codex:** optional. Without the `codex` CLI signed in, the Codex tile shows `N/A` and Codex sessions
  aren't counted. If the user wants Codex, ask before installing: `brew install --cask codex`, then they run
  `codex login` themselves. The ChatGPT app (`brew install --cask chatgpt`, about 3 GB with unpacking) only adds
  the logo on the Touch Bar.
- **No Gemini:** optional. Gemini limits and active sessions come from the Antigravity CLI (`agy`). Without it
  the Gemini tile shows `N/A`. If the user wants it, ask before installing: `brew install --cask antigravity-cli`,
  then they run `agy` once themselves to sign in with Google. Do not answer its sign-in or trust prompts.

## 2. Check the Claude Code status line

Claude limits reach the Touch Bar through Claude Code's status line. Check whether one is set already:

```bash
/usr/bin/python3 -I -c "import json,os;p=os.path.expanduser('~/.claude/settings.json');print((json.load(open(p)).get('statusLine') or {}).get('command','') if os.path.exists(p) else '')"
```

- **Empty, or it already contains `aiusagetracker`:** nothing to decide. Go to step 3.
- **Some other command:** the user has their own status line. Ask them:
  "You already have a Claude Code status line. Keep it and also feed the Touch Bar (recommended), or skip
  Claude limits?" If they choose to keep it, run the installer in step 3 with `AIUSAGE_CHAIN_STATUSLINE=1`.
  Their command keeps working unchanged, and uninstalling restores it exactly.

## 3. Run the installer

From the repo root (add `AIUSAGE_CHAIN_STATUSLINE=1 ` in front if the user chose that in step 2):

```bash
./scripts/install.sh
```

It builds a universal app (Apple Silicon + Intel) with `swiftc`, which takes about a minute. It then
installs background agents and the Fn buttons and starts everything. If it fails, show the user the
error output. Don't retry blindly.

## 4. One-time steps only the user can do

Tell the user to do these things, and wait until they say they are done (without a Touch Bar, only 2 and 4):

1. **Turn on the Fn buttons** (Touch Bar only): System Settings → General → Login Items & Extensions → Extensions →
   Quick Actions → **Touch Bar**, and tick the five buttons. You may open the pane for them:
   `open "x-apple.systempreferences:com.apple.ExtensionsPreferences"`
2. **Trust the probe folder in Claude Code** (needed for automatic Claude limit checks). In Terminal:
   ```bash
   cd ~/Library/Application\ Support/aiusagetracker/probe && claude
   ```
   Sign in if asked, choose **Yes, I trust this folder**, then type `/exit`.
3. **Allow location** if macOS asks (Touch Bar only). It is used only for the weather on the Status layer.
4. **Add the widget** (optional): click the date in the menu bar → **Edit Widgets** → search "AI Usage" →
   pick Bars, Speedometer or Rings.

## 5. Verify

```bash
launchctl list | grep com.aiusagetracker        # expect app, quota, codex-sessions and (if step 2 allowed it) claude-probe
/usr/bin/python3 -I "$HOME/Library/Application Support/aiusagetracker/runtime/scripts/claude-probe.py"   # expect "... ok ..."
NODE=$(/usr/bin/plutil -extract ProgramArguments.0 raw ~/Library/LaunchAgents/com.aiusagetracker.quota.plist)
"$NODE" "$HOME/Library/Application Support/aiusagetracker/runtime/ai-quota.mjs" --once   # one collection pass; prints Claude/Codex windows or errors
osascript -e 'tell application "Claude" to activate'; sleep 3; screencapture -x -b /tmp/touchbar.png   # Touch Bar only
```

Without a Touch Bar, check the menu bar instead: `grep "no Touch Bar" ~/Library/Logs/aiusagetracker-app.log`
should print "menu bar and widget only", and the limits ("5h NN% … 7d NN% …") sit left of the menu bar icons.

Open `/tmp/touchbar.png` with the Read tool and describe it. With Claude in front, the Touch Bar should show the
Claude logo, `5h NN%` and `7d NN%` with reset times, `|`, Codex (icon or label) with its limits or `N/A`, `|`,
a blue Gemini sparkle with its limits or `N/A`, then `active N` and `waiting N`.

Troubleshooting:

- **Claude shows `N/A`:** the probe printed `folder_not_trusted` (redo step 4.2), `not_logged_in` (sign in
  to Claude Code), or `no_data`. Claude Code only reports limits for subscription plans, not API keys.
  Check the log at `~/Library/Logs/aiusagetracker-claude-probe.log`.
- **Claude shows a grey `~NN%`:** the data is more than 30 minutes old or its reset time has passed.
  Check that the `claude-probe` agent is loaded (step 5, first line).
- **Codex shows `N/A`:** Codex is not installed or not signed in (`codex_not_found` in quota.json).
- **Gemini shows `N/A`:** `agy_not_found` in quota.json means the Antigravity CLI is missing; any other error
  usually means it isn't signed in. Run `agy -p /usage --output-format json` to see what it says.
- **Counts look wrong:** Claude counts come from `~/.claude/sessions/*.json` (`busy` = active,
  `waiting` = waiting, live processes only; an `idle` session whose last turn asked the user a question
  also counts as waiting, see `claude.asking`). Codex and Gemini counts come from
  `~/Library/Caches/aiusagetracker/codex-sessions.json`; run
  `"$NODE" "$HOME/Library/Application Support/aiusagetracker/runtime/scripts/codex-sessions.mjs" --once` to
  see them, and check `~/Library/Logs/aiusagetracker-codex-sessions.log`.

## Behaviour to explain to the user

- The AI layer shows while the Claude or ChatGPT app is in front, and in every app while a session is waiting
  for the user. Otherwise apps get their normal Touch Bar back. Hold **Fn** to pick another layer (Status,
  Apps, System Controls, Native).
- Gemini sessions count towards `active` only; Antigravity has no waiting state to read yet.
- The same limits also show in the macOS menu bar next to the clock (with an orange ⏳N while sessions
  wait); click it for reset times and a refresh button. `"menuBar": {"enabled": false}` in
  `~/Library/Application Support/aiusagetracker/settings.json` turns it off (then restart the app:
  `launchctl bootout gui/$(id -u)/com.aiusagetracker.app; launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.aiusagetracker.app.plist`).
- There is also an **AI Usage** widget: click the date and time in the menu bar → Edit Widgets → search
  "AI Usage" and drag it in. Adding it is a GUI step for the user. If it doesn't appear, check
  `pluginkit -m -p com.apple.widgetkit-extension | grep aiusagetracker`.
- A background check asks Claude Code's smallest model for a one-letter reply every 10 minutes, about 144
  tiny requests a day against the user's plan. To change that, edit `StartInterval` in
  `~/Library/LaunchAgents/com.aiusagetracker.claude-probe.plist`.
- Your own layout lives in `~/Library/Application Support/aiusagetracker/profiles.json`. Updates never
  overwrite it. When updating an older install, its AI layer won't have the Gemini tile: offer to copy the `ai`
  profile from `config/profiles.json` into it (back up the user's file first).
- An install made under one of the project's old names (touchbar-layers / `com.touchbarlayers.*`, or
  aiintouchbar / `com.aiintouchbar.*`) is migrated by
  `./scripts/install.sh` automatically: old background processes stop and settings move over. A widget the
  user had placed has to be added again.

## Update or uninstall

- **Update:** `git pull && ./scripts/install.sh`. It keeps the user's layout and Fn checkboxes.
- **Uninstall:** run `./scripts/uninstall.sh --dry-run` first, show the user what it will remove, and run
  `./scripts/uninstall.sh` only after they confirm. It restores the original Touch Bar settings and their
  original status line.
