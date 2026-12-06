#!/usr/bin/env bash
# 把 plugin 帶的 coralline 程式同步到 ~/.claude/coralline/
#
# statusLine 指向的是 ~/.claude/coralline/statusline.sh 這個固定路徑
# （coralline 的佈景主題與執行時資料也都寫死在這個目錄），
# 所以 plugin 更新後，由本腳本在開 session 時把新版程式搬過去。
#
# 只在內容不同時複製；執行時資料（burn-5h.tsv、limit-*.d 等）不碰。
# 由 SessionStart hook 呼叫時 stdout 會進入模型上下文，所以全程不輸出。

ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
SRC="$ROOT/coralline"
DEST="$HOME/.claude/coralline"

[ -f "$SRC/statusline.sh" ] || exit 0
mkdir -p "$DEST/themes"

sync_file() { cmp -s "$1" "$2" || cp "$1" "$2"; }

sync_file "$SRC/statusline.sh" "$DEST/statusline.sh"
sync_file "$SRC/configure.sh" "$DEST/configure.sh"
sync_file "$SRC/LICENSE" "$DEST/LICENSE"
for t in "$SRC"/themes/*.conf; do
  sync_file "$t" "$DEST/themes/${t##*/}"
done
# 讓所有 session 一起重繪的切換腳本；UserPromptSubmit hook 與「狀態列喚醒重繪」都呼叫這個固定路徑
sync_file "$ROOT/scripts/refresh-all.sh" "$DEST/refresh-all.sh"
chmod +x "$DEST/statusline.sh" "$DEST/configure.sh" "$DEST/refresh-all.sh"
exit 0
