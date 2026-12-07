# buty-statusline for Claude Code on Windows - the coralline status line with personal settings
# Install:
#   irm https://raw.githubusercontent.com/ayii0111/buty-statusline-win/main/install.ps1 | iex
# or download, review, then run:
#   irm https://raw.githubusercontent.com/ayii0111/buty-statusline-win/main/install.ps1 -OutFile install.ps1
#   .\install.ps1
# Re-running it updates everything.
# (kept ASCII-only so Windows PowerShell 5.1 reads it correctly with or without a BOM)
#
# What it does:
#   1. installs the plugin (it syncs coralline to ~/.claude/coralline/ at every session start)
#   2. downloads jq.exe (Git for Windows has none) to ~/.claude/coralline/bin/
#   3. runs scripts/setup.sh in Git Bash: sync, ~/.claude/coralline.conf (only if absent), statusLine
#   4. registers a scheduled task that redraws every session's status line on unlock / wake

# Runs inside a script block: `irm | iex` runs this text in the caller's session,
# so it must never call `exit` (that would close the window).
& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    $Plugin = 'buty-statusline'
    $Market = 'buty-statusline-win'
    $Source = 'ayii0111/buty-statusline-win'
    $MacMarket = 'plugins-hybrid'   # the macOS version
    $Id = "$Plugin@$Market"
    $Task = 'buty-statusline-wake-redraw'
    $ClaudeDir = Join-Path $HOME '.claude'
    $AppDir = Join-Path $env:LOCALAPPDATA $Plugin
    $JqUrl = 'https://github.com/jqlang/jq/releases/latest/download'
    $JqAsset = 'jq-windows-amd64.exe'

    function Invoke-Claude {
        $out = & claude @args 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0) { throw "[$Plugin] claude $($args -join ' ') failed:`n$out" }
        $out
    }

    function Find-GitBash {
        $cands = @()
        if ($env:CLAUDE_CODE_GIT_BASH_PATH) { $cands += $env:CLAUDE_CODE_GIT_BASH_PATH }
        $git = Get-Command git.exe -ErrorAction SilentlyContinue
        if ($git) {
            # ...\Git\cmd\git.exe or ...\Git\bin\git.exe or ...\Git\mingw64\bin\git.exe
            $d = Split-Path $git.Source
            foreach ($up in @('..', '..\..')) { $cands += Join-Path $d "$up\bin\bash.exe" }
        }
        $cands += "$env:ProgramFiles\Git\bin\bash.exe", "$env:LOCALAPPDATA\Programs\Git\bin\bash.exe"
        foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath $c)) { return (Resolve-Path -LiteralPath $c).Path } }
        $null
    }

    Write-Host "Installing $Id ..." -ForegroundColor Cyan
    if ($env:OS -ne 'Windows_NT') { throw "[$Plugin] this is the Windows version; on macOS use buty-statusline@$MacMarket" }
    if (-not (Get-Command claude -ErrorAction SilentlyContinue)) { throw "[$Plugin] claude not found; install Claude Code first" }
    $Bash = Find-GitBash
    if (-not $Bash) { throw "[$Plugin] Git Bash not found; install Git for Windows (Claude Code needs it too)" }

    # ---- 1. plugin ----
    $markets = Invoke-Claude plugin marketplace list
    if ($markets -match "(?m)\b$([regex]::Escape($Market))\s*$") {
        [void](Invoke-Claude plugin marketplace update $Market)
        Write-Host "  + marketplace updated: $Market" -ForegroundColor Green
    } else {
        [void](Invoke-Claude plugin marketplace add $Source)
        Write-Host "  + marketplace added: $Source" -ForegroundColor Green
    }
    $plugins = Invoke-Claude plugin list
    if ($plugins -match [regex]::Escape($Id)) {
        [void](Invoke-Claude plugin update $Id)
        Write-Host "  + plugin updated: $Id" -ForegroundColor Green
    } else {
        [void](Invoke-Claude plugin install $Id --scope user)
        Write-Host "  + plugin installed: $Id" -ForegroundColor Green
    }
    if ($plugins -match "\b$([regex]::Escape($Plugin))@(?!$([regex]::Escape($Market))\b)") {
        Write-Warning "[$Plugin] the macOS version is also installed; remove it: claude plugin uninstall $Plugin@$MacMarket"
    }

    # The version just installed: the installPath Claude Code recorded. The cache can still hold
    # an older version that a running session uses, and its folder may be the most recently
    # written one, so the folder times cannot tell which is current.
    $cache = Join-Path $ClaudeDir "plugins\cache\$Market\$Plugin"
    $root = $null
    try {
        $installed = Get-Content -LiteralPath (Join-Path $ClaudeDir 'plugins\installed_plugins.json') -Raw | ConvertFrom-Json
        $entry = @($installed.plugins."$Plugin@$Market") | Where-Object { $_.scope -eq 'user' } | Select-Object -First 1
        if ($entry -and (Test-Path -LiteralPath (Join-Path $entry.installPath 'scripts\setup.sh'))) { $root = Get-Item -LiteralPath $entry.installPath }
    } catch { }
    if (-not $root) {
        # Fallback: the highest version folder.
        $root = Get-ChildItem -LiteralPath $cache -Directory -ErrorAction SilentlyContinue |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'scripts\setup.sh') } |
            Sort-Object { $v = $null; if ([version]::TryParse($_.Name, [ref]$v)) { $v } else { [version]'0.0' } }, LastWriteTime |
            Select-Object -Last 1
    }
    if (-not $root) { throw "[$Plugin] installed plugin not found under $cache" }

    # ---- 2. jq ----
    $binDir = Join-Path $ClaudeDir 'coralline\bin'
    $jq = Join-Path $binDir 'jq.exe'
    New-Item -ItemType Directory -Force -Path $binDir | Out-Null
    $tmp = "$jq.download"
    Invoke-WebRequest -Uri "$JqUrl/$JqAsset" -OutFile $tmp -UseBasicParsing
    $sums = (Invoke-WebRequest -Uri "$JqUrl/sha256sum.txt" -UseBasicParsing).Content
    if ($sums -is [byte[]]) { $sums = [Text.Encoding]::ASCII.GetString($sums) }
    $line = ($sums -split "`n") | Where-Object { $_ -match "\s\*?$([regex]::Escape($JqAsset))\s*$" } | Select-Object -First 1
    if (-not $line) { Remove-Item -LiteralPath $tmp -Force; throw "[$Plugin] no checksum for $JqAsset" }
    $want = ($line -split '\s+')[0].ToLower()
    $got = (Get-FileHash -LiteralPath $tmp -Algorithm SHA256).Hash.ToLower()
    if ($want -ne $got) { Remove-Item -LiteralPath $tmp -Force; throw "[$Plugin] jq checksum mismatch" }
    Move-Item -LiteralPath $tmp -Destination $jq -Force
    Write-Host "  + jq: $jq" -ForegroundColor Green

    # ---- 3. sync, config, statusLine (Git Bash) ----
    $setup = (Join-Path $root.FullName 'scripts\setup.sh').Replace('\', '/')
    & $Bash $setup install
    if ($LASTEXITCODE -ne 0) { throw "[$Plugin] setup.sh install failed" }

    # ---- 4. scheduled task: redraw every session on unlock / wake ----
    try {
        New-Item -ItemType Directory -Force -Path $AppDir | Out-Null
        $vbs = Join-Path $AppDir 'wake-redraw.vbs'
        $refresh = (Join-Path $ClaudeDir 'coralline\refresh-all.sh').Replace('\', '/')
        # wscript runs bash with a hidden window (style 0); paths are doubled-quoted for VBScript
        $cmd = '"""' + $Bash + '"" ""' + $refresh + '"""'
        [IO.File]::WriteAllText($vbs, "CreateObject(""WScript.Shell"").Run $cmd, 0, False`r`n", [Text.Encoding]::Unicode)

        $user = "$env:USERDOMAIN\$env:USERNAME"
        $ns = 'Root/Microsoft/Windows/TaskScheduler'
        $unlock = New-CimInstance -CimClass (Get-CimClass -Namespace $ns -ClassName MSFT_TaskSessionStateChangeTrigger) -ClientOnly
        $unlock.Enabled = $true
        $unlock.StateChange = 8   # SessionUnlock
        $unlock.UserId = $user
        $resume = New-CimInstance -CimClass (Get-CimClass -Namespace $ns -ClassName MSFT_TaskEventTrigger) -ClientOnly
        $resume.Enabled = $true
        $resume.Subscription = "<QueryList><Query Id=""0"" Path=""System""><Select Path=""System"">*[System[Provider[@Name='Microsoft-Windows-Power-Troubleshooter'] and EventID=1]]</Select></Query></QueryList>"

        $action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\wscript.exe" -Argument "`"$vbs`""
        $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
            -ExecutionTimeLimit (New-TimeSpan -Minutes 2) -MultipleInstances IgnoreNew
        Register-ScheduledTask -TaskName $Task -TaskPath '\' -Action $action -Trigger @($unlock, $resume) `
            -Principal $principal -Settings $settings -Force `
            -Description 'buty-statusline: redraw every Claude Code status line after unlock or wake' | Out-Null
        Write-Host "  + scheduled task: $Task (unlock / wake)" -ForegroundColor Green
    } catch {
        Write-Warning "[$Plugin] could not register the scheduled task ($($_.Exception.Message)); status lines will not redraw on unlock / wake"
    }

    Write-Host "Done! Restart Claude Code. Needs a Nerd Font in the terminal (e.g. MesloLGS NF)." -ForegroundColor Cyan
    Write-Host "settings.json was backed up to settings.json.bak-$Plugin"
    Write-Host "Uninstall: irm https://raw.githubusercontent.com/$Source/main/uninstall.ps1 | iex"
}
