#!/usr/bin/env bash
# refresh-all —— 讓所有開著的 cc session 立刻重繪一次狀態列
#
# 狀態列平時不定時刷新（refreshInterval 0），cc 只在自己的 session 有事件時重繪。
# 但 5h/7d 用量是整個帳號共用的，而且重置時間一到就該歸零，所以這些時候要讓所有 session 一起重繪：
#   - 任何一個 session 送出 prompt（UserPromptSubmit hook）
#   - 解鎖、從睡眠喚醒（Windows 工作排程器的 buty-statusline-wake-redraw）
#
# 做法（實測過）：每個 session 都監看 ~/.claude/settings.json，執行中改 refreshInterval 會即時生效，
# 約 2.5 秒後開始刷新；只重寫檔案或改其他欄位都不會觸發。所以：
#   改成 1 → 等到最後一次觸發後 HOLD 秒 → 改回 0
# 只取代這個數字，其他內容原樣保留；寫暫存檔再改名，避免寫到一半被讀到。
#
# 同時觸發時只有一個在做：拿到鎖的負責改回 0，其他的只更新「最後觸發時間」來延長等待。
#
# 用法：refresh-all.sh        前景執行（約 HOLD 秒後結束）
#       refresh-all.sh --bg   丟到背景立刻返回（給 hook 用，不拖慢送出 prompt）

SETTINGS="$HOME/.claude/settings.json"
STATE_DIR="$HOME/.claude/coralline"
LOCK="$STATE_DIR/refresh-all.lock"
STAMP="$STATE_DIR/refresh-all.last"
HOLD=5          # 秒；生效延遲約 2.5 秒，留到每個 session 至少重繪一次
STALE=60        # 秒；持鎖的程序異常結束時，鎖超過這麼久就接手
MAXRUN=50       # 秒；保險：不管怎樣，跑這麼久就改回 0 並結束（要小於 STALE，免得被接手後兩支並存）

if [ "${1:-}" = "--bg" ]; then
  # hook 會等 stdout 關閉；全部導到 /dev/null 並脫離，hook 立刻返回
  if command -v nohup >/dev/null 2>&1; then
    nohup bash "${BASH_SOURCE[0]}" </dev/null >/dev/null 2>&1 &
  else
    bash "${BASH_SOURCE[0]}" </dev/null >/dev/null 2>&1 &
  fi
  exit 0
fi

[ -f "$SETTINGS" ] || exit 0
mkdir -p "$STATE_DIR"

# 舊版 bash（例如 macOS 的 3.2）不支援 printf '%(%s)T'（取到空值會讓下面的等待永遠不結束），
# 不支援時改用 date；Git Bash 是 bash 5，通常走前者
if printf -v NOW '%(%s)T' -1 2>/dev/null && [ -n "$NOW" ]; then
  now() { printf -v NOW '%(%s)T' -1; }
else
  now() { NOW=$(date +%s); }
fi

# 把 refreshInterval 改成 $1；值相同就不動
# 欄位不存在時（claude plugin install 等指令改寫 settings.json 會把值為 0 的 refreshInterval 拿掉，
# 實測），在 "statusLine": { 後面補上；沒有 statusLine 或寫法認不出來就不動
# 用 sed 而不用 bash 的字串取代：/bin/bash 3.2 對 50 KB 的設定檔做取代要跑超過 1 分鐘（11/12 實測）
set_interval() {
  local re='"refreshInterval"[[:space:]]*:[[:space:]]*' sl='"statusLine"[[:space:]]*:[[:space:]]*\{' expr tmp
  if grep -Eq "$re[0-9.]+" "$SETTINGS"; then
    grep -Eq "$re$1([^0-9.]|\$)" "$SETTINGS" && return 0
    expr="s/($re)[0-9.]+/\\1$1/"
  else
    grep -Eq "$sl" "$SETTINGS" || return 0
    expr="s/($sl)/\\1\"refreshInterval\": $1, /"
  fi
  tmp=$(mktemp "$SETTINGS.XXXXXX") || return 0
  sed -E "$expr" "$SETTINGS" > "$tmp" && chmod 600 "$tmp" && mv -f "$tmp" "$SETTINGS" || rm -f "$tmp"
}

# 使用者自己把 refreshInterval 設成大於 0（例如 1，讓 model-call 的讀秒每秒跳）時，
# 每個 session 本來就會定時重繪，不需要觸發，也不能在結束時改回 0。
# 沒有鎖才算使用者的設定：有鎖時這個 1 是另一支 refresh-all 暫時改的，照常延長它的等待。
if [ ! -d "$LOCK" ] &&
   grep -Eq '"refreshInterval"[[:space:]]*:[[:space:]]*0*[1-9][0-9.]*|"refreshInterval"[[:space:]]*:[[:space:]]*0\.[0-9]*[1-9]' "$SETTINGS"; then
  exit 0
fi

now; printf '%s\n' "$NOW" > "$STAMP"

if ! mkdir "$LOCK" 2>/dev/null; then
  # 已有人在做：上面已延長等待。鎖太舊代表持有者異常結束，接手
  now
  lock_age=$(( NOW - $(stat -c %Y "$LOCK" 2>/dev/null || echo "$NOW") ))
  [ "$lock_age" -ge "$STALE" ] || exit 0
  rm -rf "$LOCK"; mkdir "$LOCK" 2>/dev/null || exit 0
fi
trap 'rm -rf "$LOCK"' EXIT

while :; do
  set_interval 1
  while :; do
    sleep 1
    now
    last=$NOW; read -r last < "$STAMP" 2>/dev/null
    [ $(( NOW - ${last:-0} )) -ge "$HOLD" ] && break
    [ "$SECONDS" -ge "$MAXRUN" ] && break
  done
  set_interval 0
  [ "$SECONDS" -ge "$MAXRUN" ] && break
  # 改回 0 的同時剛好有人觸發（它拿不到鎖就走了），就再做一輪
  read -r after < "$STAMP" 2>/dev/null
  [ "${after:-0}" -gt "${last:-0}" ] || break
done
