# buty-statusline for Claude Code on Windows - uninstall
#   irm https://raw.githubusercontent.com/ayii0111/buty-statusline-win/main/uninstall.ps1 | iex
# Removes the statusLine entry (or only this tool's row in a shared wrapper), ~/.claude/coralline/,
# the scheduled task and the plugin. ~/.claude/coralline.conf is yours and is kept.
# (kept ASCII-only so Windows PowerShell 5.1 reads it correctly with or without a BOM)

& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    $Plugin = 'buty-statusline'
    $Market = 'buty-statusline-win'
    $Source = 'ayii0111/buty-statusline-win'
    $Id = "$Plugin@$Market"
    $Task = 'buty-statusline-wake-redraw'
    $ClaudeDir = Join-Path $HOME '.claude'
    $AppDir = Join-Path $env:LOCALAPPDATA $Plugin

    function Find-GitBash {
        $cands = @()
        if ($env:CLAUDE_CODE_GIT_BASH_PATH) { $cands += $env:CLAUDE_CODE_GIT_BASH_PATH }
        $git = Get-Command git.exe -ErrorAction SilentlyContinue
        if ($git) {
            $d = Split-Path $git.Source
            foreach ($up in @('..', '..\..')) { $cands += Join-Path $d "$up\bin\bash.exe" }
        }
        $cands += "$env:ProgramFiles\Git\bin\bash.exe", "$env:LOCALAPPDATA\Programs\Git\bin\bash.exe"
        foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath $c)) { return (Resolve-Path -LiteralPath $c).Path } }
        $null
    }

    Write-Host "Uninstalling $Id ..." -ForegroundColor Cyan

    # ---- statusLine and ~/.claude/coralline/ (needs jq, which lives in coralline\bin: do this first) ----
    $Bash = Find-GitBash
    if ($Bash) {
        $cache = Join-Path $ClaudeDir "plugins\cache\$Market\$Plugin"
        $root = Get-ChildItem -LiteralPath $cache -Directory -ErrorAction SilentlyContinue |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'scripts\setup.sh') } |
            Sort-Object LastWriteTime | Select-Object -Last 1
        $tmpDir = $null
        if ($root) {
            $setup = Join-Path $root.FullName 'scripts\setup.sh'
        } else {
            $tmpDir = Join-Path ([IO.Path]::GetTempPath()) ("$Plugin-" + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Force -Path (Join-Path $tmpDir 'scripts') | Out-Null
            $setup = Join-Path $tmpDir 'scripts\setup.sh'
            Invoke-WebRequest -Uri "https://raw.githubusercontent.com/$Source/main/scripts/setup.sh" -OutFile $setup -UseBasicParsing
        }
        $hasJq = (Test-Path -LiteralPath (Join-Path $ClaudeDir 'coralline\bin\jq.exe')) -or (Get-Command jq -ErrorAction SilentlyContinue)
        if ($hasJq) {
            & $Bash $setup.Replace('\', '/') uninstall
            if ($LASTEXITCODE -ne 0) { Write-Warning "[$Plugin] setup.sh uninstall failed; check statusLine in $ClaudeDir\settings.json" }
        } else {
            Write-Warning "[$Plugin] jq not found; statusLine in settings.json was left as is"
            Remove-Item -LiteralPath (Join-Path $ClaudeDir 'coralline') -Recurse -Force -ErrorAction SilentlyContinue
        }
        if ($tmpDir) { Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue }
    } else {
        Write-Warning "[$Plugin] Git Bash not found; statusLine in settings.json was left as is"
        Remove-Item -LiteralPath (Join-Path $ClaudeDir 'coralline') -Recurse -Force -ErrorAction SilentlyContinue
    }

    # ---- scheduled task ----
    if (Get-ScheduledTask -TaskName $Task -TaskPath '\' -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $Task -TaskPath '\' -Confirm:$false
        Write-Host "  - scheduled task removed: $Task" -ForegroundColor Green
    }
    if (Test-Path -LiteralPath $AppDir) { Remove-Item -LiteralPath $AppDir -Recurse -Force }

    # ---- plugin ----
    if (Get-Command claude -ErrorAction SilentlyContinue) {
        $plugins = & claude plugin list 2>&1 | Out-String
        if ($plugins -match [regex]::Escape($Id)) {
            $out = & claude plugin uninstall $Id 2>&1 | Out-String
            if ($LASTEXITCODE -ne 0) { throw "[$Plugin] claude plugin uninstall failed:`n$out" }
            Write-Host "  - plugin removed: $Id" -ForegroundColor Green
        }
        $markets = & claude plugin marketplace list 2>&1 | Out-String
        if ($markets -match "(?m)\b$([regex]::Escape($Market))\s*$") {
            $out = & claude plugin marketplace remove $Market 2>&1 | Out-String
            if ($LASTEXITCODE -ne 0) { throw "[$Plugin] claude plugin marketplace remove failed:`n$out" }
            Write-Host "  - marketplace removed: $Market" -ForegroundColor Green
        }
    }
    Write-Host "$Plugin has been uninstalled. Restart Claude Code." -ForegroundColor Cyan
}
