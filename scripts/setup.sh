#!/usr/bin/env bash
# buty-statusline-win 的 settings.json／程式部分，由 install.ps1、uninstall.ps1 透過 Git Bash 呼叫
#
#   setup.sh install    同步程式、放入設定檔、接上 statusLine
#   setup.sh uninstall  拿掉 statusLine、刪除 ~/.claude/coralline/
#
# 與 macOS 版 install.sh／uninstall.sh 的第 2 部分相同；plugin 安裝、jq 下載與工作排程器由 PowerShell 處理。
# statusLine 的路徑寫成 C:/Users/... 的形式，Git Bash 與 cmd 都認得。
set -e

NAME="buty-statusline"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLAUDE_DIR="$HOME/.claude"   # coralline 寫死 $HOME/.claude，不跟 CLAUDE_CONFIG_DIR
SETTINGS="$CLAUDE_DIR/settings.json"
CONF="$CLAUDE_DIR/coralline.conf"
WRAPPER="$CLAUDE_DIR/statusline-wrapper.sh"
BEGIN_MARK="# >>> $NAME >>>"
END_MARK="# <<< $NAME <<<"
PATH="$CLAUDE_DIR/coralline/bin:$PATH"

winpath() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi; }
SELF_CMD="bash \"$(winpath "$CLAUDE_DIR")/coralline/statusline.sh\""
WRAPPER_CMD="bash \"$(winpath "$WRAPPER")\""

command -v jq >/dev/null 2>&1 || { echo "x jq not found" >&2; exit 1; }

# 把字串包成單引號 shell literal（內部單引號轉義為 '\''）
squote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

# jq 寫回 settings.json：Windows 版 jq 輸出 CRLF，去掉 CR
wait_refresh() {  # 本工具的 refresh-all.sh 正在背景改 settings.json 時先等它結束（最多 60 秒）
  local i=0
  while [ -d "$CLAUDE_DIR/coralline/refresh-all.lock" ] && [ $i -lt 60 ]; do sleep 1; i=$((i + 1)); done
}

jq_settings() {
  local tmp
  tmp=$(mktemp)
  jq "$@" "$SETTINGS" | tr -d '\r' > "$tmp"
  mv "$tmp" "$SETTINGS"
}

strip_block() {  # 從入口檔拿掉本工具的 marker 區塊與未標記的 coralline 行
  awk -v b="$BEGIN_MARK" -v e="$END_MARK" '
    $0 == b { skip = 1; next }
    skip && $0 == e { skip = 0; next }
    skip { next }
    /^run / && index($0, "/.claude/coralline/statusline.sh") { next }
    { print }
  ' "$WRAPPER" | cat -s
}

do_install() {
  CLAUDE_PLUGIN_ROOT="$ROOT" bash "$ROOT/scripts/sync.sh"
  echo "  + synced: $CLAUDE_DIR/coralline/"

  if [ -f "$CONF" ]; then
    echo "  = config kept: $CONF"
  else
    cp "$ROOT/config/coralline.conf" "$CONF"
    echo "  + config added: $CONF"
  fi

  wait_refresh
  [ -f "$SETTINGS" ] || printf '{}\n' > "$SETTINGS"
  cp "$SETTINGS" "$SETTINGS.bak-$NAME"
  local prev new_cmd block_run tmp
  prev=$(jq -r '.statusLine.command // empty' "$SETTINGS" | tr -d '\r')
  block_run="run $(squote "$SELF_CMD")"

  rewrite_wrapper() {  # 區塊放到 run() 定義之後（第一列）
    tmp=$(mktemp)
    strip_block | awk -v b="$BEGIN_MARK" -v e="$END_MARK" -v r="$block_run" '
      { print }
      /^run\(\) \{/ && !done { print ""; print b; print r; print e; done = 1 }
    ' | cat -s > "$tmp"
    mv "$tmp" "$WRAPPER"
  }

  case "$prev" in
    *statusline-wrapper.sh*)
      [ -f "$WRAPPER" ] || { echo "x statusLine points to $WRAPPER but it does not exist" >&2; exit 1; }
      rewrite_wrapper
      new_cmd="$prev"
      echo "  + added to the shared statusline wrapper (first row): $WRAPPER"
      ;;
    ""|*"/.claude/coralline/statusline.sh"*)
      new_cmd="$SELF_CMD"
      ;;
    *)
      cat > "$WRAPPER" <<'WRAPPER_HEAD'
#!/usr/bin/env bash
# statusline-wrapper —— statusLine 統一入口
#
# 每個工具一行 run '<指令>'，由上而下依序輸出，各自佔一列。
# stdin（CC 給的 statusLine JSON）只能讀一次，故先緩存再分別餵給每個工具。
#
# 帶 marker 的區塊由各工具的 install / uninstall 腳本自行維護，請勿手動編輯。

input=$(cat)
run() { printf '%s' "$input" | eval "$1"; }

WRAPPER_HEAD
      printf 'run %s\n' "$(squote "$prev")" >> "$WRAPPER"
      rewrite_wrapper
      new_cmd="$WRAPPER_CMD"
      echo "  + existing statusLine kept in a shared wrapper: $WRAPPER"
      echo "    (previous command: $prev)"
      ;;
  esac

  # refreshInterval 預設為 0（事件驅動）；必須存在，refresh-all.sh 是用字串取代改這個數字。
  # 使用者已設成大於 0 的值（例如 1，讓 model-call 的讀秒每秒跳）就保留，refresh-all.sh 那時也不會動它
  jq_settings --arg cmd "$new_cmd" '.statusLine = ((.statusLine // {}) + { type: "command", command: $cmd,
    refreshInterval: (.statusLine.refreshInterval | if type == "number" and . > 0 then . else 0 end) })'
  echo "  + statusLine: $new_cmd (refreshInterval $(jq -r '.statusLine.refreshInterval' "$SETTINGS" | tr -d '\r'))"
}

do_uninstall() {
  wait_refresh
  local prev="" drop=0 tmp
  [ -f "$SETTINGS" ] && prev=$(jq -r '.statusLine.command // empty' "$SETTINGS" | tr -d '\r')
  case "$prev" in
    *statusline-wrapper.sh*)
      if [ -f "$WRAPPER" ]; then
        tmp=$(mktemp)
        strip_block > "$tmp"
        mv "$tmp" "$WRAPPER"
        echo "  - removed from the shared statusline wrapper: $WRAPPER"
        if ! grep -q '^run ' "$WRAPPER"; then
          rm -f "$WRAPPER"
          drop=1
        fi
      fi
      ;;
    *"/.claude/coralline/statusline.sh"*)
      drop=1
      ;;
  esac
  if [ "$drop" = 1 ]; then
    cp "$SETTINGS" "$SETTINGS.bak-$NAME"
    jq_settings 'del(.statusLine)'
    echo "  - statusLine removed from settings.json"
  elif [[ $prev == *statusline-wrapper.sh* ]] && [ -f "$WRAPPER" ]; then
    # 入口檔還有其他工具：refreshInterval 0 是本工具的事件驅動設定，交還出去。
    # model-call 的讀秒與閃爍要每秒刷新（它自己安裝時的值）；其他工具則回到 Claude Code 的預設
    cp "$SETTINGS" "$SETTINGS.bak-$NAME"
    if grep -q 'statusline-model-call/' "$WRAPPER"; then
      jq_settings '.statusLine.refreshInterval = 1'
      echo "  = statusLine.refreshInterval set back to 1 for model-call"
    else
      jq_settings 'del(.statusLine.refreshInterval)'
    fi
  fi
  rm -rf "$CLAUDE_DIR/coralline"
  echo "  - deleted: $CLAUDE_DIR/coralline/"
  [ -f "$CONF" ] && echo "  = config kept: $CONF"
  return 0
}

case "${1:-}" in
  install) do_install ;;
  uninstall) do_uninstall ;;
  *) echo "usage: setup.sh install|uninstall" >&2; exit 2 ;;
esac
