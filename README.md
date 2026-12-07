# buty-statusline-win

[buty-statusline](https://github.com/ayii0111/buty-statusline) 的 Windows 版：把 [coralline](https://github.com/Nanako0129/coralline)（Powerlevel10k 風格的 Claude Code 狀態列）連同本機修改與個人設定打包，一鍵安裝。

```
~/explore  ⬡ ▰▱▱▱▱▱▱▱▱▱ 9%  ◆ Opus 5.5  ψ med  5h ▰▰▰▰▱▱▱▱▱▱ 35% ↺1h21m  7d ▰▱▱▱▱▱▱▱▱▱ 5% ↺6d07h
```

## 安裝／移除（Windows）

需求：Windows 10 x64 以上、[Claude Code](https://docs.claude.com/en/docs/claude-code)、Git for Windows（Claude Code 本來就需要）、終端機使用 Nerd Font（例如 MesloLGS NF）。

一鍵安裝：

```powershell
irm https://raw.githubusercontent.com/ayii0111/buty-statusline-win/main/install.ps1 | iex
```

或先下載、檢視內容後再執行：

```powershell
irm https://raw.githubusercontent.com/ayii0111/buty-statusline-win/main/install.ps1 -OutFile install.ps1
# 使用者自行檢視內容
.\install.ps1
```

移除：

```powershell
irm https://raw.githubusercontent.com/ayii0111/buty-statusline-win/main/uninstall.ps1 | iex
```

請一律用這兩個腳本，只用 `claude plugin install／uninstall` 會裝不完整（`statusLine` 設定與 `~/.claude/coralline/` 都在 plugin 之外）。重新執行安裝指令即可更新。不要和 macOS 版（`buty-statusline@plugins-hybrid`）同時安裝。

## 安裝做了什麼

| 步驟 | 內容 |
|---|---|
| plugin `buty-statusline@buty-statusline-win` | 帶著 coralline 程式；`SessionStart` hook 把程式同步到 `~/.claude/coralline/`；`UserPromptSubmit` hook 讓所有 session 重繪 |
| jq | Git for Windows 沒有 jq，從 [jqlang/jq](https://github.com/jqlang/jq) 下載 `jq.exe`（驗證 SHA256）到 `~/.claude/coralline/bin/` |
| `scripts/setup.sh`（Git Bash） | 同步程式；`~/.claude/coralline.conf` 不存在才放入；接上 `statusLine`（`refreshInterval: 0`；原本已設成大於 0 就保留），原 `settings.json` 備份為 `settings.json.bak-buty-statusline` |
| 工作排程器 `buty-statusline-wake-redraw` | 解鎖、從睡眠喚醒時執行 `refresh-all.sh`，讓所有 session 重繪（以 `wscript` 隱藏視窗執行 Git Bash，不需系統管理員權限） |

可以和 [model-call-statusline-win](https://github.com/ayii0111/model-call-statusline-win) 同時安裝（順序不限）：共用統一入口，coralline 在第一列；`refreshInterval` 由本工具設為 0，移除本工具時若 model-call 還在會改回 1；兩邊的安裝與移除都會等 `refresh-all.sh` 改完 `settings.json` 再動手。詳見 model-call-statusline-win 的說明。

想讓狀態列定時刷新（例如 model-call 的讀秒每秒跳），把 `~/.claude/settings.json` 的 `statusLine.refreshInterval` 改成大於 0 的秒數即可：`refresh-all.sh` 看到大於 0 就不再觸發、也不會改回 0，重新安裝也會保留。代價是每個開著的 session 每 N 秒都執行一次狀態列腳本（Windows 的 Git Bash 上一次約 0.7 秒）。改回 0 就恢復事件驅動。

`statusLine` 依現況接上：沒人用就直接指向 coralline；已有其他指令就建立統一入口 `~/.claude/statusline-wrapper.sh`，本工具在第一列、原指令在下。移除時只拿掉本工具那一列。設定檔 `~/.claude/coralline.conf` 是你的，移除時保留。

## 與 macOS 版的差異

- 安裝／移除改成 PowerShell 腳本，`settings.json` 與統一入口的處理沿用原本的 bash 邏輯（`scripts/setup.sh`，在 Git Bash 執行）
- 狀態列指令的路徑寫成 `C:/Users/...` 形式；`statusline.sh` 開頭把 `~/.claude/coralline/bin` 加進 PATH 以找到 jq
- 「狀態列喚醒重繪」由 launchd + Swift 程式改成工作排程器（解鎖、睡眠喚醒兩個觸發條件）
- `refresh-all.sh`：鎖的時間改用 GNU `stat -c %Y`；沒有 `nohup` 時直接背景執行
- `.gitattributes` 固定 `.sh`、`.conf` 為 LF，避免 Git for Windows 轉成 CRLF 讓 bash 出錯

其餘（事件驅動刷新、用量歸零、多 session 取較高用量、去除列首空白）與 macOS 版相同，見原 repo 的說明。

coralline 採 MIT 授權，版權屬原作者，見 `coralline/LICENSE`。
