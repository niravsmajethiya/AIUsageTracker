Claude and Codex usage limits plus active / waiting-for-approval session counts on your MacBook Pro's Touch Bar, plus Status, Apps, System Controls and Native layers.

**Install** (Terminal):

```bash
cd ~/Downloads
curl -fLO https://github.com/niravsmajethiya/AIUsageTracker/releases/latest/download/aiusagetracker.zip
unzip -oq aiusagetracker.zip && cd aiusagetracker && ./scripts/install.sh
```

The zip contains the source and a prebuilt universal `AIUsageTracker.app` (Apple Silicon and Intel, macOS 12+), so no Swift build is needed. The app is ad‑hoc signed, not notarized. See the README for requirements, the one‑time setup steps and uninstall.
