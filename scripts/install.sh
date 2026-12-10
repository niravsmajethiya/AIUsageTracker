#!/bin/bash
# Установка touchbar-ai-monitor. Повторный запуск безопасен: обновляет файлы, галочки в настройках не сбрасывает,
# если названия кнопок Fn не менялись.
#
#   ./scripts/install.sh                    установить или обновить (свою раскладку profiles.json не трогает)
#   ./scripts/install.sh --reset-profiles   заодно вернуть стандартную раскладку из config/
#
# Что ставится (всё только в домашней папке пользователя):
#   ~/Library/Application Support/touchbar-layers/   приложение, рабочая копия сборщика, настройки, резервная копия настроек Fn
#   ~/Library/LaunchAgents/com.touchbarlayers.*.plist   автозапуск: приложение, сборщик, проверка Claude
#   ~/Library/Services/<кнопки Fn>.workflow             быстрые действия меню Fn
#   ~/.local/bin/claude                                 команда для Claude Code из приложения Claude
#   ~/.claude/settings.json → statusLine                строка состояния Claude Code (остаток лимитов)
# Откат: ./scripts/uninstall.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SUPPORT="$HOME/Library/Application Support/touchbar-layers"
RUNTIME="$SUPPORT/runtime"
APP="$SUPPORT/TouchBarLayers.app"
AGENTS="$HOME/Library/LaunchAgents"
# Node.js: TBL_NODE, затем обычные места установки, затем PATH.
NODE="${TBL_NODE:-}"
if [ -z "$NODE" ]; then
  for c in "$HOME/.local/node/bin/node" /opt/homebrew/bin/node /usr/local/bin/node; do [ -x "$c" ] && { NODE="$c"; break; }; done
fi
[ -n "$NODE" ] || NODE="$(command -v node || true)"
# Готовое приложение из релиза (prebuilt/) ставим без сборки; иначе собираем из исходников.
PREBUILT="$ROOT/prebuilt/TouchBarLayers.app"
UIDN="$(id -u)"
say() { printf '• %s\n' "$*"; }

[ -n "$NODE" ] && [ -x "$NODE" ] || { echo "Не найден Node.js 18+. Поставьте Node (например, с nodejs.org) или укажите путь в TBL_NODE." >&2; exit 1; }
[ -x /usr/bin/python3 ] || { echo "Не найден /usr/bin/python3 (ставится вместе с Xcode Command Line Tools)." >&2; exit 1; }
[ -d "$PREBUILT" ] || command -v swiftc >/dev/null || { echo "Не найден swiftc (нужен Xcode или Command Line Tools)." >&2; exit 1; }

mkdir -p "$SUPPORT/bin" "$SUPPORT/backup" "$SUPPORT/probe" "$AGENTS" "$HOME/Library/Logs"

# 1. Резервная копия штатных настроек Fn — один раз, до первых изменений.
BK="$SUPPORT/backup/touchbar.agent.plist"
if [ ! -f "$BK" ]; then
  defaults export com.apple.touchbar.agent "$BK" 2>/dev/null || /usr/bin/python3 -I -c "import plistlib;plistlib.dump({},open('$BK','wb'))"
  say "сохранены исходные настройки Touch Bar"
fi

# 2. Приложение.
if [ -d "$PREBUILT" ]; then
  say "приложение: готовая сборка из релиза"
  rm -rf "$APP.new" && cp -R "$PREBUILT" "$APP.new"
else
  say "сборка приложения"
  "$ROOT/scripts/build-app.sh" >/dev/null
  rm -rf "$APP.new" && cp -R "$ROOT/build/TouchBarLayers.app" "$APP.new"
fi

# 3. Рабочая копия сборщика и скриптов (папку проекта после установки можно двигать).
say "копирование файлов"
rm -rf "$RUNTIME.new" && mkdir -p "$RUNTIME.new/scripts" "$RUNTIME.new/config"
cp -R "$ROOT/ai-quota.mjs" "$ROOT/lib" "$RUNTIME.new/"
cp "$ROOT/config/settings.json" "$ROOT/config/profiles.json" "$RUNTIME.new/config/"
cp "$ROOT"/scripts/{claude-probe.py,claude-statusline.mjs,claude-cli.sh,codex-sessions.mjs,tbl-switch.sh,make-quick-actions.mjs} "$RUNTIME.new/scripts/"
cp "$ROOT/scripts/claude-statusline.mjs" "$ROOT/scripts/statusline-chain.sh" "$SUPPORT/bin/"
[ -f "$SUPPORT/settings.json" ] || cp "$ROOT/config/settings.json" "$SUPPORT/settings.json"

# 4. Останавливаем старые агенты, подменяем файлы, запускаем заново.
#    Если дальше что-то сломается, агенты всё равно поднимутся (trap), чтобы Touch Bar не остался без приложения.
# Какие агенты запускать. Проверку Claude включаем, только если строка состояния Claude Code наша (см. шаг 6).
AGENT_LIST="quota app codex-sessions"
start_agents() {
  for a in $AGENT_LIST; do
    launchctl bootstrap "gui/$UIDN" "$AGENTS/com.touchbarlayers.$a.plist" 2>/dev/null || true
  done
}
# Проверяем, что агенты действительно запущены: иначе сообщаем об ошибке и выходим с ненулевым кодом.
verify_agents() {
  local bad=""
  for a in $AGENT_LIST; do launchctl print "gui/$UIDN/com.touchbarlayers.$a" >/dev/null 2>&1 || bad="$bad $a"; done
  if [ -n "$bad" ]; then
    echo "Ошибка: не запустились фоновые процессы:$bad. Журналы: ~/Library/Logs/touchbar-layers-*.log" >&2
    return 1
  fi
}
trap 'echo "Ошибка установки, возвращаю фоновые процессы" >&2; start_agents' ERR
AGENT_LIST="quota app codex-sessions claude-probe"  # если что-то сломается до шага 6, поднимем то, что было
for a in app quota codex-sessions claude-probe; do launchctl bootout "gui/$UIDN/com.touchbarlayers.$a" 2>/dev/null || true; done
rm -rf "$APP" "$RUNTIME"; mv "$APP.new" "$APP"; mv "$RUNTIME.new" "$RUNTIME"

render() { sed -e "s#__NODE__#$NODE#g" -e "s#__DIR__#$RUNTIME#g" -e "s#__APP__#$APP#g" -e "s#__HOME__#$HOME#g" "$1" > "$2"; }
for a in app quota codex-sessions claude-probe; do render "$ROOT/com.touchbarlayers.$a.plist" "$AGENTS/com.touchbarlayers.$a.plist"; done

# 5. Кнопки меню Fn (не трогает уже существующие одинаковые — галочки сохраняются).
say "кнопки меню Fn"
"$NODE" "$RUNTIME/scripts/make-quick-actions.mjs" "$@"

# 6. Команда claude и строка состояния Claude Code.
CL="$HOME/.local/bin/claude"
if [ ! -e "$CL" ] || grep -q "touchbar-layers\|Claude Code, который уже лежит" "$CL" 2>/dev/null; then
  mkdir -p "$HOME/.local/bin"; cp "$ROOT/scripts/claude-cli.sh" "$CL"; chmod +x "$CL"
fi
# Необязательный шаг: если настройки Claude Code повреждены или строка состояния чужая, лимиты Claude
# не собираем и фоновую проверку не включаем (иначе она тратила бы лимит впустую).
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
    if os.path.exists(p) and not os.path.exists(p + '.tbl-backup'): shutil.copy(p, p + '.tbl-backup')
    os.makedirs(os.path.dirname(p), exist_ok=True)
    d['statusLine'] = {'type': 'command', 'command': c}
    json.dump(d, open(p, 'w'), indent=2)

if not cur:
    save(cmd); print('• строка состояния Claude Code подключена')
elif cur in (cmd, chain_cmd):
    pass
elif 'touchbar-layers' in cur:
    if os.path.exists(orig_file):
        save(chain_cmd)  # our wrapper with updated paths
    elif cur.startswith('"') and cur.endswith('claude-statusline.mjs"'):
        save(cmd)        # our plain command with old paths
    else:
        print('• Claude Code status line already feeds touchbar-layers (custom setup): left as is')
elif os.environ.get('TBL_CHAIN_STATUSLINE') == '1':
    open(orig_file, 'w').write(cur)
    save(chain_cmd)
    print('• Claude Code status line: your command keeps working and now also feeds the Touch Bar')
else:
    print('• строка состояния Claude Code уже занята другой командой: не трогаю, плитка Claude будет пустой')
    print('  (to keep it and still show Claude limits, rerun with TBL_CHAIN_STATUSLINE=1)')
    sys.exit(3)
PY
CLAUDE_RC=$?
set -e
case $CLAUDE_RC in
  0) AGENT_LIST="quota app codex-sessions claude-probe" ;;
  3) rm -f "$AGENTS/com.touchbarlayers.claude-probe.plist" ;;
  *) rm -f "$AGENTS/com.touchbarlayers.claude-probe.plist"
     say "не удалось подключить строку состояния Claude Code (проверьте ~/.claude/settings.json); проверка Claude выключена, остальное установлено" ;;
esac

# 7. Запуск.
trap - ERR
start_agents
verify_agents || exit 1
say "готово. Если появились новые кнопки Fn, включите их: Системные настройки → Основные → Объекты входа и расширения → Расширения → Быстрые действия → Touch Bar."
