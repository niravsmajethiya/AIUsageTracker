# AIUsageTracker

### Claude, Codex and Gemini usage limits, plus your active and waiting AI sessions, always in sight on your Mac: in the menu bar, in Notification Centre widgets and, on MacBook Pros that have one, on the Touch Bar.

See how much of your Claude, Codex and Gemini plans is left and when each window resets. Also see how many AI
sessions are working right now and how many are **waiting for your answer**, without switching windows.

Works on **any Mac with macOS 12 or newer**, Apple Silicon (M1–M4…) or Intel. Free and open source (MIT).
No API keys, no Keychain access, no tokens read or stored.

![Menu bar: Claude 5h 72% left, 7d 48% left, with reset times and the dropdown listing sessions](docs/screens/hero-menu-bar.png)

![Notification Centre widgets: Bars, Rings and Speedometer showing Claude, Codex and Gemini limits](docs/screens/hero-widgets.png)

![Touch Bar: Claude, Codex and Gemini limits with reset times, then active and waiting sessions](docs/screens/hero-touch-bar.png)

On a MacBook Pro with a Touch Bar, the AI layer appears automatically while the Claude or ChatGPT (Codex) app is in
front, **and in every app while a session is waiting for you**, so you know to go back and answer. Otherwise each
app keeps its own Touch Bar (Chrome's address bar, Slack's suggestions, and so on).

---

## Install

### With Claude Code (recommended for teammates)

```bash
git clone https://github.com/niravsmajethiya/AIUsageTracker.git
cd AIUsageTracker
claude
```

Then type `/install-aiusagetracker`, or just say "install this". The skill
([.claude/skills/install-aiusagetracker](.claude/skills/install-aiusagetracker/SKILL.md)) checks
your Mac, asks before changing anything that's already set up, runs the installer, walks you through the
three one-time clicks, and checks the result on your Touch Bar.

### By hand

```bash
git clone https://github.com/niravsmajethiya/AIUsageTracker.git
cd AIUsageTracker
./scripts/install.sh
```

If you already have your own Claude Code status line, run `AIUSAGE_CHAIN_STATUSLINE=1 ./scripts/install.sh`.
Your status line keeps working and also feeds the Touch Bar; uninstalling puts it back exactly as it was.

Then, once:

1. **Enable the Fn buttons.** System Settings → General → Login Items & Extensions → Extensions → Quick
   Actions → **Touch Bar**, tick the five buttons. macOS does not let apps do this for you.
2. **Trust the probe folder in Claude Code** (for Claude limits). In Terminal:

   ```bash
   cd ~/Library/Application\ Support/aiusagetracker/probe && claude
   ```

   Sign in if asked, answer **Yes, I trust this folder** (an empty folder used only for limit checks), then
   type `/exit`.
3. **Allow location** if macOS asks (only for weather on the Status layer).

Running `install.sh` again updates everything in place and keeps your own layout and Fn checkboxes.
`./scripts/install.sh --reset-profiles` goes back to the default layout.

## Requirements

- Any Mac, **Apple Silicon or Intel**, **macOS 12+** (the widget needs macOS 13+). The app is built as a
  universal binary. Tested on Apple Silicon; the Intel build compiles and links but hasn't been run on Intel
  hardware yet, so reports are welcome.
- **No Touch Bar?** (MacBook Air, iMac, Mac mini, MacBook Pros from 2023 on.) The installer detects this and
  sets up the menu bar limits and the widget only: no Fn buttons, and the Touch Bar settings are left alone.
  The detection reads the Touch Bar hardware from the IORegistry. To force it, put `"touchBar": "on"` or
  `"off"` in `~/Library/Application Support/aiusagetracker/settings.json` (default `"auto"`).
- Command Line Tools for Xcode (`xcode-select --install`). They provide `/usr/bin/python3` and `swiftc`.
- Node.js 18+ (nodejs.org, Homebrew on either chip, or set `AIUSAGE_NODE=/path/to/node`).
- **Claude:** the Claude desktop app (it ships Claude Code) and a Pro, Max, Team or Enterprise plan.
- **Codex** (optional): the `codex` CLI (`brew install --cask codex`), signed in with `codex login`. Without
  it the Codex tile shows `N/A`. Install the ChatGPT desktop app too (`brew install --cask chatgpt`) to get
  its logo on the Touch Bar; otherwise the tile is labelled "Codex".
- **Gemini** (optional): the Antigravity CLI (`brew install --cask antigravity-cli`, command `agy`), signed in
  once by running `agy`. Without it the Gemini tile shows `N/A`.

## The AI layer

![The AI layer: Claude limits | Codex limits | Gemini limits, then active and waiting sessions](docs/screens/ai-layer.png)

```
 [Claude] 5h 89% 2h 44m  7d 63% 4d 1h  |  [Codex] 30d 99% 29d 23h  |  [Gemini] 7d 93% 6d 23h     active 1  waiting 1
           │   │   └ time until this window resets                                                 │         └ sessions waiting for you
           │   └ percent left (never "used"), coloured by how much is left                         └ sessions working right now
           └ window length, as reported by the provider
```

Windows differ by plan: Codex may show 5h and 7d or a single 30d window, Gemini 5h and/or 7d. The default
layout uses compact tiles (no bars) so all three fit; set `"compact": false` on a `quota` tile to get the
remaining-share bar back.

| Colour | Remaining |
|---|---|
| 🟢 green | > 60 % |
| 🟡 yellow | 30–60 % |
| 🟠 orange | 10–30 % |
| 🔴 red | < 10 % |
| ⚪ grey + `~` | data is more than 30 minutes old, or its reset time has passed; the last known value is kept |

`N/A` means there has never been any data. It never pretends you have 100 %.

**Sessions.** `active` counts Claude Code, Codex and Gemini (Antigravity CLI) sessions that are working on a
turn, and turns green above zero. `waiting` counts Claude Code and Codex sessions stopped until you respond:
approval prompts and questions, plus Claude sessions whose turn **ended by asking you something** (a question
with buttons in the Claude app, an unanswered question or plan approval, or a final message ending in `?`). It turns orange as soon as one is waiting. Antigravity doesn't expose a
waiting state yet, so Gemini sessions only count towards `active`. Both include Claude Code in Terminal and
the Claude desktop app, plus Codex and Antigravity sessions in Terminal, and refresh every second (Codex and
Gemini every 2 seconds).

**When it shows.** `appProfiles` in your `profiles.json` maps app bundle ids to layers. By default
`com.anthropic.claudefordesktop` (Claude) and `com.openai.codex` (the ChatGPT app, home of Codex) show the AI layer; every other app gets its own
Touch Bar, or the layer you last picked with <kbd>Fn</kbd>. While `waiting` is above zero the AI layer is shown in
every app; when nothing is waiting any more, the app's own Touch Bar comes back.

Tap a logo or limit to open that app; long-press a limit to refresh it now.

## In the menu bar too

The same limits sit in the macOS menu bar, next to the clock: each provider of the AI layer with its icon and
% left and time until reset per window ("5h 82% 17m  7d 62% 3d23h"), plus an orange ⏳ with the number of
sessions waiting for you. Plenty left reads as plain
text; yellow, orange and red appear as a limit runs low, and `~` marks old data.

![Menu bar: Claude 5h 82% resets in 17m, 7d 62% resets in 3d 23h](docs/screens/menu-bar.png)

Click it for every window with its reset time ("5h  88% left  resets in 2h 35m (Thu 15:30)"), active and
waiting sessions, **Refresh limits now**, the Touch Bar layer picker (on Macs with a Touch Bar) and Quit. It
shows the providers of your AI layer, so removing a tile there removes it here as well. On a Touch Bar Mac,
turn it off with `"menuBar": {"enabled": false}` in `settings.json` (the item then just shows the current layer
name). Without a Touch Bar the limits always show, since the menu bar is where they live.

## Notification Centre widget

Three widget styles show the same limits with "resets in …" countdowns, plus active and waiting sessions.
Pick one or several in the gallery:

| Style | Sizes | Looks like |
|---|---|---|
| **AI Usage · Bars** | small, medium, large | % left and a bar per window |
| **AI Usage · Speedometer** | small, medium, large | a red-to-green gauge per window with a needle at the % left |
| **AI Usage · Rings** | small, medium | concentric rings, one colour per window, with a legend |

<img src="docs/screens/widget-speedometer.png" width="364" alt="Speedometer widget, medium"> <img src="docs/screens/widget-rings.png" width="170" alt="Rings widget, small">

Click the date and time in the menu bar, then **Edit Widgets**, search for *AI Usage* (from *TouchBar AI
Monitor*) and drag a style into Notification Centre or onto the desktop. Needs macOS 13 or newer.

The widget is sandboxed and can only read `~/Library/Caches/aiusagetracker/`. The app writes `widget.json`
there (the AI layer's providers and the session counts) and asks macOS to redraw the widget when limits or
counts change. macOS limits how often widgets redraw, so the menu bar and Touch Bar stay the real-time view.

## More layers

| Fn button | What the Touch Bar shows |
|---|---|
| 🤖 **AI** | Claude, Codex and Gemini limits, active and waiting sessions |
| 📊 **Status** | Crypto and currency rates (BTC and EUR/USD by default) · VPN, free disk space, battery (only when unplugged) · outside temperature, weather icon, clock |
| ⚙️ **System Controls** | The stock macOS Control Strip (brightness, volume, media) |
| 📱 **Native** | The stock buttons of the frontmost app |
| 📅 **Apps** | Large app icons, tap to launch |

## How it works

```
   ai-quota.mjs (Node, every 5 min) ──► ~/Library/Caches/aiusagetracker/*.json ──┐
     • Codex: codex app-server (JSON-RPC)            ▲                             │
     • Gemini: agy -p /usage                         │                             │
     • BTC / FX / weather                            │                             ▼
   claude-probe.py (every 10 min) ──► Claude Code status line → rate_limits    AIUsageTracker.app (Swift,
                                                                               universal) draws the layer
   ~/.claude/sessions/<pid>.json (written by Claude Code itself) ────────────► with the private Touch Bar API
   codex-sessions.mjs (every 2 s) ──► Codex daemon + agy sessions ──► codex-sessions.json ──┘
```

- **Claude limits.** Claude Code passes `rate_limits` (5-hour and 7-day) to its status line command. Every
  10 minutes `claude-probe.py` opens Claude Code in a pseudo-terminal, asks the smallest model for a
  one-letter reply, and the status line script saves **only** those numbers.
- **Codex limits.** `ai-quota.mjs` asks the local `codex app-server` for `account/rateLimits/read`. The
  account id in the response is discarded.
- **Gemini limits.** `ai-quota.mjs` runs `agy -p /usage --output-format json`, which reads the Antigravity
  quota without starting a conversation or spending tokens, and keeps the "Gemini Models" group.
- **Sessions.** Each running Claude Code process keeps `~/.claude/sessions/<pid>.json` with a `status` of
  `busy`, `waiting` or `idle`. The app reads these every second and skips processes that have exited. This
  is an internal Claude Code file, not a documented interface: if a future version changes it, the tile
  shows 0 instead of failing.
- **Questions at the end of a turn.** Claude Code marks a session `idle` once its turn ends, even when that
  turn ended with a question for you. For idle sessions `codex-sessions.mjs` reads the end of the session's
  transcript (`~/.claude/projects/…/<session>.jsonl`, read-only, last 1 MB) and counts it as waiting until you
  reply. Only the shape of the last turn is used; nothing is stored or sent anywhere.
- **Codex sessions.** Codex runs a shared local app-server daemon that knows each session's status
  (`active`, with `waitingOnApproval` / `waitingOnUserInput` flags, or `idle`). `codex-sessions.mjs` asks it
  over its Unix socket every 2 seconds, but only while a `codex` process is running, and counts a session only
  if its process is still open in the same folder. The daemon keeps closed sessions listed as waiting, so this
  check stops them from being counted. This uses Codex's experimental app-server protocol.
- **Gemini sessions.** A working Antigravity CLI session keeps its conversation database open.
  `codex-sessions.mjs` finds it with `lsof` and reads (read-only) the status of the newest step: generating or
  running a tool counts as active. Only the status number is read, never the conversation. This is internal
  Antigravity storage, so a future version may need an update.
- **Layer switching.** The app watches which app is in front and applies `appProfiles`; a waiting session
  overrides that with the layer that has the `sessions` tile. The Fn buttons are
  Automator Quick Actions that write `state.json` and post a Darwin notification.

### Customize

Your copies live in `~/Library/Application Support/aiusagetracker/` and updates never overwrite them. After
editing, pick any layer with <kbd>Fn</kbd> to reload.

- **`profiles.json`**: layers, tiles and `appProfiles`. Tile types: `quota`, `sessions`, `appIcon`,
  `value`, `clock`, `vpn`, `disk`, `battery`, `weatherIcon`, `flexibleSpace`, `text`. Every tile can have
  `onTap` and `onLongPress` actions (`launchApp`, `openURL`, `refreshQuota`, `switchProfile`). An `appIcon`
  with a `label` shows that text while the app is not installed, or an SF Symbol (`symbol`, tinted with
  `color`) if one is set. A `quota` tile takes `provider` (`claude`, `codex`, `gemini`) and `compact`.
- **Market tiles**: `{ "type": "value", "label": "ETH", "source": "crypto:ETH", "format": "usd" }`, or
  `fx:EUR/USD` with `"format": "rate"`.
- **`settings.json`**: `"menuBar": {"enabled": true}` shows the limits in the menu bar. Weather location: `"location": {"auto": true}` follows your Mac, or set `"auto":
  false` with a fixed `"weather": {"name": "Berlin", "lat": 52.52, "lon": 13.41}`.

## Privacy and costs

- **Keychain is never touched**, and no OAuth tokens are read or stored.
- **Claude checks use your plan:** about 144 one-letter requests a day to the smallest model. Change
  `StartInterval` in `~/Library/LaunchAgents/com.aiusagetracker.claude-probe.plist`, or remove that agent
  to turn them off.
- **Session counts are local:** only `status` and `pid` are read from Claude Code's session files.
  Nothing leaves your Mac.
- **Weather** sends your coordinates rounded to 0.1° (about 11 km) to Open-Meteo. Remove the weather tiles
  to send none. Market data requests contain no personal data.
- Caches are written with mode `0600` and contain only percentages, reset times and public prices.

## Uninstall

```bash
./scripts/uninstall.sh --dry-run   # show what would be removed
./scripts/uninstall.sh             # remove everything
```

This restores your original Touch Bar and Fn settings and your original Claude Code status line. It removes
the Fn buttons this project created, the background agents, the app, its settings, cache and logs. It does
not touch Node.js, your Claude Code sign-in, or the location permission.

## Caveats

- **Private API.** Custom layers use Apple's private `DFRFoundation` framework (like MTMR and Pock). No SIP
  changes, no code injection, but a future macOS may break it.
- **Ad-hoc signing.** The app is built locally and signed ad hoc. After a rebuild macOS may ask for the
  location permission again.
- **Fn button order** is decided by macOS (alphabetical by title).
- **Renamed from touchbar-layers (briefly AIinTouchBar).** Re-running `./scripts/install.sh` over an install made under an old name
  stops its background processes and moves your settings, layout and Fn backup to the new
  `~/Library/Application Support/aiusagetracker`. A widget you had placed needs to be added again.

## Development

```bash
node --test test/*.test.mjs                      # unit tests for the data layer
./scripts/build-app.sh                           # universal app into build/ (AIUSAGE_ARCHS="arm64" for one arch)
node ai-quota.mjs --once                         # one collection pass, prints a summary
```

```
.claude/skills/     Claude Code install skill
app/Sources/        Swift app: private Touch Bar wrapper, layers, tiles, menu bar limits (MenuBar.swift)
app/Widget/         Notification Centre widget (WidgetKit extension, sandboxed)
ai-quota.mjs        collector daemon (Claude status line file, Codex, Gemini, market data, weather)
scripts/codex-sessions.mjs   Codex + Gemini active / waiting session counter
lib/                pure functions, covered by tests
scripts/            install, uninstall, Quick Action generator, Claude probe and status line
config/             default profiles and settings
```

## License

[MIT](LICENSE).

*Not affiliated with Apple, OpenAI, Google or Anthropic. ChatGPT, Codex, Gemini, Antigravity, Claude and Touch Bar are trademarks of their respective owners.*
