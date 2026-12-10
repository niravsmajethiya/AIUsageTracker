Claude and Codex usage limits plus active / waiting-for-approval session counts on your MacBook Pro's Touch Bar, plus Status, Apps, System Controls and Native layers.

**Install** (Terminal):

```bash
cd ~/Downloads
curl -fLO https://github.com/niravmajethiya/AIinTouchBar/releases/latest/download/aiintouchbar.zip
unzip -oq aiintouchbar.zip && cd aiintouchbar && ./scripts/install.sh
```

The zip contains the source and a prebuilt universal `AIinTouchBar.app` (Apple Silicon and Intel, macOS 12+), so no Swift build is needed. The app is ad‑hoc signed, not notarized. See the README for requirements, the one‑time setup steps and uninstall.
