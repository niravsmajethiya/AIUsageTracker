Claude and Codex usage limits plus active / waiting-for-approval session counts on your MacBook Pro's Touch Bar, plus Status, Apps, System Controls and Native layers.

**Install** (Terminal):

```bash
cd ~/Downloads
curl -fLO https://github.com/niravmajethiya/touchbar-ai-monitor/releases/latest/download/touchbar-ai-monitor.zip
unzip -oq touchbar-ai-monitor.zip && cd touchbar-ai-monitor && ./scripts/install.sh
```

The zip contains the source and a prebuilt universal `TouchBarLayers.app` (Apple Silicon and Intel, macOS 12+), so no Swift build is needed. The app is ad‑hoc signed, not notarized. See the README for requirements, the one‑time setup steps and uninstall.
