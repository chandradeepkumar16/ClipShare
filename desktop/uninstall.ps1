param(
    [switch]$Silent,
    [switch]$VerifyOnly,
    [switch]$RemoveReceivedFiles,
    [int]$WaitPid = 0,
    [string]$InstallDir = "",
    [string]$SessionToken = "",
    [switch]$ShowUI,
    [string]$SelfCleanupScriptPath = ""
)

$ErrorActionPreference = "SilentlyContinue"

function Get-AncestorPids([int]$StartPid) {
    $ancestors = New-Object 'System.Collections.Generic.HashSet[int]'
    $cur = $StartPid
    for ($i = 0; $i -lt 12; $i++) {
        [void]$ancestors.Add($cur)
        try {
            $p = Get-CimInstance Win32_Process -Filter "ProcessId=$cur" -ErrorAction SilentlyContinue
            if (-not $p -or -not $p.ParentProcessId -or $p.ParentProcessId -eq 0 -or $ancestors.Contains([int]$p.ParentProcessId)) { break }
            $cur = [int]$p.ParentProcessId
        } catch { break }
    }
    return $ancestors
}

$script:ExcludedPids = Get-AncestorPids -StartPid $PID

function Get-ClipShareInstallCandidates {
    $list = New-Object 'System.Collections.Generic.List[string]'
    if ($InstallDir -and $InstallDir.Trim()) { [void]$list.Add($InstallDir.Trim()) }
    foreach ($regPath in @(
        "HKCU:\Software\ClipShare",
        "HKLM:\Software\ClipShare",
        "HKLM:\Software\WOW6432Node\ClipShare"
    )) {
        try {
            $v = (Get-ItemProperty -Path $regPath -Name "InstallDir" -ErrorAction SilentlyContinue).InstallDir
            if ($v -and $v.Trim()) { [void]$list.Add($v.Trim()) }
        } catch {}
    }
    foreach ($defDir in @(
        (Join-Path $env:LOCALAPPDATA "Programs\ClipShare"),
        (Join-Path $env:ProgramFiles "ClipShare"),
        (Join-Path ${env:ProgramFiles(x86)} "ClipShare")
    )) {
        if ($defDir -and $defDir.Trim()) { [void]$list.Add($defDir.Trim()) }
    }

    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $out = @()
    foreach ($item in $list) {
        try {
            $full = [System.IO.Path]::GetFullPath($item).TrimEnd('\')
            if ($full -and $seen.Add($full)) { $out += $full }
        } catch {}
    }
    return $out
}

function Get-ClipShareProcesses {
    # Do not name this $matches: PowerShell's case-insensitive automatic
    # $Matches variable is overwritten by each -match expression below.
    $processMatches = @()
    $installCandidates = Get-ClipShareInstallCandidates
    $procs = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue
    foreach ($p in $procs) {
        $procId = [int]$p.ProcessId
        if ($script:ExcludedPids.Contains($procId)) { continue }
        $name = [string]$p.Name
        $cmd = [string]$p.CommandLine
        $exe = [string]$p.ExecutablePath

        $isMatch = $false
        if ($name -ieq "ClipShare.exe" -or $name -ieq "ClipShareWindow.exe") {
            $isMatch = $true
        } elseif (($name -ieq "wscript.exe" -or $name -ieq "cscript.exe") -and $cmd -match "(ClipShare-Silent\.vbs|Run-Silent\.vbs)") {
            $isMatch = $true
        } elseif ($name -ieq "node.exe" -and $cmd -match "server\.js") {
            foreach ($dir in $installCandidates) {
                if ($cmd.IndexOf($dir, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    $isMatch = $true
                    break
                }
            }
        } elseif (($name -ieq "powershell.exe" -or $name -ieq "pwsh.exe") -and $cmd -match "(notch\.ps1|toast\.ps1|media_control\.ps1|clipshare_input\.ps1|clipshare_minimize_main\.ps1|clipshare_restore_main\.ps1|clipshare_notch_style\.ps1|clipshare_win_style\.ps1)") {
            $isMatch = $true
        } elseif ($name -ieq "msedge.exe" -and ($cmd -match "--app=http://127\.0\.0\.1:52520" -or $cmd -match "clipshare_notch_profile")) {
            $isMatch = $true
        } elseif ($name -ieq "cmd.exe" -and $cmd -match "Launch-ClipShare") {
            $isMatch = $true
        } elseif ($exe) {
            foreach ($dir in $installCandidates) {
                if ($exe.StartsWith($dir + "\", [System.StringComparison]::OrdinalIgnoreCase)) {
                    # Do not terminate an NSIS uninstaller executable if invoked directly by user/Windows Settings
                    if ($name -notmatch "^(Uninstall|Au_|Un_)") {
                        $isMatch = $true
                    }
                    break
                }
            }
        }

        if ($isMatch) {
            $processMatches += $p
        }
    }
    return $processMatches
}

function Get-ClipShareDataPaths([switch]$IncludeSelfTemp) {
    $paths = New-Object 'System.Collections.Generic.List[string]'
    foreach ($p in @(
        (Join-Path $env:LOCALAPPDATA "ClipShare"),
        (Join-Path $env:APPDATA "ClipShare"),
        (Join-Path $env:ProgramData "ClipShare"),
        (Join-Path $env:USERPROFILE ".clipshare_id"),
        (Join-Path $env:USERPROFILE ".clipshare_trusted.json"),
        (Join-Path $env:USERPROFILE ".clipshare_transfers.json"),
        (Join-Path $env:USERPROFILE ".clipshare_ss_state.json"),
        (Join-Path $env:TEMP "clipshare_pending"),
        (Join-Path $env:TEMP "clipshare_clip_ss"),
        (Join-Path $env:TEMP "clipshare_notch_profile"),
        (Join-Path $env:TEMP "clipshare_input.ps1"),
        (Join-Path $env:TEMP "clipshare_minimize_main.ps1"),
        (Join-Path $env:TEMP "clipshare_restore_main.ps1"),
        (Join-Path $env:TEMP "clipshare_notch_style.ps1"),
        (Join-Path $env:TEMP "clipshare_win_style.ps1")
    )) {
        [void]$paths.Add($p)
    }

    try {
        Get-ChildItem -Path $env:TEMP -Filter "clipshare_*" -ErrorAction SilentlyContinue | ForEach-Object {
            $full = $_.FullName
            if (-not $IncludeSelfTemp -and $SelfCleanupScriptPath -and ($full -ieq $SelfCleanupScriptPath)) { return }
            if (-not $IncludeSelfTemp -and ($full -ieq $PSCommandPath)) { return }
            if (-not $paths.Contains($full)) { [void]$paths.Add($full) }
        }
    } catch {}

    return $paths
}

function Get-ClipShareShortcutPaths {
    $items = New-Object 'System.Collections.Generic.List[string]'
    foreach ($dir in @(
        (Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\ClipShare"),
        (Join-Path $env:ProgramData "Microsoft\Windows\Start Menu\Programs\ClipShare")
    )) {
        if (Test-Path $dir) { [void]$items.Add($dir) }
    }

    foreach ($folder in @(
        ([Environment]::GetFolderPath('Startup')),
        ([Environment]::GetFolderPath('CommonStartup')),
        ([Environment]::GetFolderPath('Desktop')),
        ([Environment]::GetFolderPath('CommonDesktopDirectory')),
        (Join-Path $env:USERPROFILE "Desktop")
    )) {
        if ($folder -and (Test-Path $folder)) {
            Get-ChildItem -Path $folder -Filter "*ClipShare*.lnk" -ErrorAction SilentlyContinue | ForEach-Object {
                if (-not $items.Contains($_.FullName)) { [void]$items.Add($_.FullName) }
            }
        }
    }
    return $items
}

function Test-NeedsElevation {
    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { return $false }

    foreach ($dir in Get-ClipShareInstallCandidates) {
        if ((Test-Path $dir) -and ($dir -match "\\Program Files")) { return $true }
    }
    if ((Test-Path "HKLM:\Software\ClipShare") -or (Test-Path "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\ClipShare")) {
        return $true
    }
    try {
        if (Get-NetFirewallRule -DisplayName "*ClipShare*" -ErrorAction SilentlyContinue) { return $true }
    } catch {}
    try {
        $tasks = schtasks /Query /FO CSV 2>$null | Select-String -Pattern "ClipShare"
        if ($tasks) { return $true }
    } catch {}
    return $false
}

function Invoke-VerifyState {
    $remaining = New-Object 'System.Collections.Generic.List[string]'

    foreach ($p in Get-ClipShareProcesses) {
        [void]$remaining.Add("Running process: $($p.Name) (PID $($p.ProcessId))")
    }

    foreach ($rk in @(
        @{ Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"; Name = "ClipShare" },
        @{ Path = "HKLM:\Software\Microsoft\Windows\CurrentVersion\Run"; Name = "ClipShare" },
        @{ Path = "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run"; Name = "ClipShare" }
    )) {
        try {
            $v = Get-ItemProperty -Path $rk.Path -Name $rk.Name -ErrorAction SilentlyContinue
            if ($null -ne $v -and $null -ne $v.($rk.Name)) {
                [void]$remaining.Add("Startup registry entry: $($rk.Path)\$($rk.Name)")
            }
        } catch {}
    }

    foreach ($key in @(
        "HKCU:\Software\ClipShare",
        "HKLM:\Software\ClipShare",
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\ClipShare",
        "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\ClipShare",
        "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\ClipShare",
        "HKCU:\Software\Classes\clipshare",
        "HKLM:\Software\Classes\clipshare"
    )) {
        if (Test-Path $key) {
            [void]$remaining.Add("Registry key: $key")
        }
    }

    foreach ($sc in Get-ClipShareShortcutPaths) {
        [void]$remaining.Add("Shortcut: $sc")
    }

    foreach ($dir in Get-ClipShareInstallCandidates) {
        if (Test-Path $dir) {
            # Ignore NSIS's own Uninstall.exe while Uninstall.exe itself is finishing its current process
            $children = @(Get-ChildItem -Path $dir -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ine "Uninstall.exe" })
            if ($children.Count -gt 0) {
                [void]$remaining.Add("Install folder: $dir ($($children.Count) item(s))")
            }
        }
    }

    foreach ($dp in Get-ClipShareDataPaths) {
        if (Test-Path $dp) {
            [void]$remaining.Add("App data/temp: $dp")
        }
    }

    try {
        $svcs = Get-Service -Name "*ClipShare*" -ErrorAction SilentlyContinue
        foreach ($s in $svcs) {
            [void]$remaining.Add("Windows service: $($s.Name)")
        }
    } catch {}

    try {
        $tasks = Get-ScheduledTask -TaskName "*ClipShare*" -ErrorAction SilentlyContinue
        foreach ($t in $tasks) {
            [void]$remaining.Add("Scheduled task: $($t.TaskName)")
        }
    } catch {}

    return $remaining
}

if ($VerifyOnly) {
    $rem = Invoke-VerifyState
    $report = @{
        passed = ($rem.Count -eq 0)
        timestamp = (Get-Date).ToString("o")
        remainingFailures = @($rem)
    }
    $report | ConvertTo-Json -Depth 4
    if ($rem.Count -eq 0) { exit 0 } else { exit 1 }
}

if (-not $Silent -and -not $ShowUI) {
    $ShowUI = $true
}

if ($ShowUI -and -not $Silent) {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $msg = "Uninstall ClipShare completely from this PC?`n`nThis will stop ClipShare & the Notch overlay, remove Startup auto-launch, uninstall application files, clear registry entries, and remove app data/cache/temp files.`n`nPersonal files in your Downloads folder will NOT be deleted."
    $res = [System.Windows.Forms.MessageBox]::Show($msg, "Uninstall ClipShare", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
    if ($res -ne [System.Windows.Forms.DialogResult]::Yes) {
        exit 0
    }
}

# Elevate transparently if system-level HKLM / Program Files targets exist
if (Test-NeedsElevation) {
    $argList = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"")
    if ($Silent) { $argList += "-Silent" }
    if ($ShowUI) { $argList += "-ShowUI" }
    if ($RemoveReceivedFiles) { $argList += "-RemoveReceivedFiles" }
    if ($WaitPid -gt 0) { $argList += "-WaitPid", "$WaitPid" }
    if ($InstallDir) { $argList += "-InstallDir", "`"$InstallDir`"" }
    if ($SelfCleanupScriptPath) { $argList += "-SelfCleanupScriptPath", "`"$SelfCleanupScriptPath`"" }
    try {
        $elevated = Start-Process -FilePath "powershell.exe" -Verb RunAs -ArgumentList $argList -Wait -PassThru
        exit $elevated.ExitCode
    } catch {
        if ($ShowUI) {
            [System.Windows.Forms.MessageBox]::Show("Administrator permission is required to uninstall system-wide ClipShare components.", "Uninstall ClipShare", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
        }
        exit 1
    }
}

$log = New-Object 'System.Collections.Generic.List[string]'

# Wait briefly if launched from inside running server.js
if ($WaitPid -gt 0) {
    for ($i = 0; $i -lt 35; $i++) {
        if (-not (Get-Process -Id $WaitPid -ErrorAction SilentlyContinue)) { break }
        Start-Sleep -Milliseconds 120
    }
}

# Step 1: Disable startup mechanisms, scheduled tasks & services FIRST so nothing respawns
foreach ($rk in @(
    "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run",
    "HKLM:\Software\Microsoft\Windows\CurrentVersion\Run",
    "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run"
)) {
    foreach ($val in @("ClipShare", "ClipShareNotch")) {
        try {
            if (Get-ItemProperty -Path $rk -Name $val -ErrorAction SilentlyContinue) {
                Remove-ItemProperty -Path $rk -Name $val -Force -ErrorAction SilentlyContinue
                [void]$log.Add("Removed startup registry value: $rk\$val")
            }
        } catch {}
    }
}

try {
    Get-ScheduledTask -TaskName "*ClipShare*" -ErrorAction SilentlyContinue | ForEach-Object {
        Stop-ScheduledTask -TaskName $_.TaskName -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $_.TaskName -Confirm:$false -ErrorAction SilentlyContinue
        [void]$log.Add("Unregistered scheduled task: $($_.TaskName)")
    }
} catch {}

try {
    Get-Service -Name "*ClipShare*" -ErrorAction SilentlyContinue | ForEach-Object {
        Stop-Service -Name $_.Name -Force -ErrorAction SilentlyContinue
        & sc.exe delete $_.Name | Out-Null
        [void]$log.Add("Stopped and deleted Windows service: $($_.Name)")
    }
} catch {}

# Step 2: Gracefully ask server to quit, then terminate remaining ClipShare processes strictly
try {
    if ($SessionToken) {
        Invoke-RestMethod -Uri "http://127.0.0.1:52520/api/app/quit" -Method Post -Headers @{ 'X-ClipShare-Session' = $SessionToken } -TimeoutSec 1 -ErrorAction SilentlyContinue | Out-Null
    }
    Start-Sleep -Milliseconds 350
} catch {}

for ($round = 0; $round -lt 2; $round++) {
    $targets = Get-ClipShareProcesses
    if ($targets.Count -eq 0) { break }
    foreach ($t in $targets) {
        try {
            Stop-Process -Id $t.ProcessId -Force -ErrorAction SilentlyContinue
            [void]$log.Add("Stopped process: $($t.Name) (PID $($t.ProcessId))")
        } catch {}
    }
    Start-Sleep -Milliseconds 500
}

# Step 3: Remove shortcuts (Start Menu, Startup folders, Desktop)
foreach ($sc in Get-ClipShareShortcutPaths) {
    try {
        Remove-Item -Path $sc -Recurse -Force -ErrorAction SilentlyContinue
        [void]$log.Add("Removed shortcut: $sc")
    } catch {}
}

# Step 4: Remove installation directories & files (preserving self-deleting NSIS Uninstall.exe via async cleanup if needed)
$installCandidates = Get-ClipShareInstallCandidates
$deferredDirs = @()
foreach ($dir in $installCandidates) {
    if (Test-Path $dir) {
        try {
            Get-ChildItem -Path $dir -Recurse -Force -ErrorAction SilentlyContinue | ForEach-Object {
                if ($_.Attributes -band [IO.FileAttributes]::ReadOnly) {
                    $_.Attributes = $_.Attributes -band (-bnot [IO.FileAttributes]::ReadOnly)
                }
            }
            Remove-Item -Path $dir -Recurse -Force -ErrorAction SilentlyContinue
            if (-not (Test-Path $dir)) {
                [void]$log.Add("Removed installation folder: $dir")
            } else {
                $deferredDirs += $dir
            }
        } catch {
            $deferredDirs += $dir
        }
    }
}

# Step 5: Remove ClipShare registry keys & firewall rules
foreach ($key in @(
    "HKCU:\Software\ClipShare",
    "HKLM:\Software\ClipShare",
    "HKLM:\Software\WOW6432Node\ClipShare",
    "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\ClipShare",
    "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\ClipShare",
    "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\ClipShare",
    "HKCU:\Software\Classes\clipshare",
    "HKLM:\Software\Classes\clipshare"
)) {
    if (Test-Path $key) {
        Remove-Item -Path $key -Recurse -Force -ErrorAction SilentlyContinue
        [void]$log.Add("Removed registry key: $key")
    }
}

try {
    Remove-NetFirewallRule -DisplayName "*ClipShare*" -ErrorAction SilentlyContinue
} catch {}

# Step 6: Clean AppData, ProgramData, Home dotfiles, and Temp files
foreach ($dp in Get-ClipShareDataPaths) {
    if (Test-Path $dp) {
        Remove-Item -Path $dp -Recurse -Force -ErrorAction SilentlyContinue
        if (-not (Test-Path $dp)) {
            [void]$log.Add("Removed data/temp item: $dp")
        }
    }
}

$dlClipShare = Join-Path (Join-Path $env:USERPROFILE "Downloads") "ClipShare"
if ($RemoveReceivedFiles -and (Test-Path $dlClipShare)) {
    Remove-Item -Path $dlClipShare -Recurse -Force -ErrorAction SilentlyContinue
    [void]$log.Add("Removed Downloads\ClipShare folder per user option.")
}

# Handle deferred directory deletion cleanly after exit (unlocks Uninstall.exe or script if inside $INSTDIR)
foreach ($dDir in $deferredDirs) {
    if (Test-Path $dDir) {
        $escaped = $dDir.Replace('"', '""')
        Start-Process -FilePath "cmd.exe" -WindowStyle Hidden -ArgumentList "/c ping -n 2 127.0.0.1 >nul & rmdir /s /q `"$escaped`""
        [void]$log.Add("Scheduled post-exit folder cleanup: $dDir")
    }
}

# Async self-cleanup of copied temp script if invoked via SelfCleanupScriptPath
if ($SelfCleanupScriptPath -and (Test-Path $SelfCleanupScriptPath)) {
    $escSelf = $SelfCleanupScriptPath.Replace('"', '""')
    Start-Process -FilePath "cmd.exe" -WindowStyle Hidden -ArgumentList "/c ping -n 2 127.0.0.1 >nul & del /f /q `"$escSelf`""
}

# Step 7: Post-Uninstall Verification
Start-Sleep -Milliseconds 300
$remaining = Invoke-VerifyState

$result = @{
    passed = ($remaining.Count -eq 0)
    timestamp = (Get-Date).ToString("o")
    removedCount = $log.Count
    remainingFailures = @($remaining)
    logs = @($log)
}

if (-not $Silent -or $ShowUI) {
    Add-Type -AssemblyName System.Windows.Forms
    if ($remaining.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show(
            "ClipShare has been completely uninstalled and verified.`n`nNo ClipShare processes, startup entries, or application files remain.",
            "Uninstall ClipShare",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Information
        ) | Out-Null
    } else {
        $remList = ($remaining -join "`n• ")
        [System.Windows.Forms.MessageBox]::Show(
            "ClipShare uninstallation completed, but some components could not be removed automatically:`n`n• $remList`n`nPlease close any open Explorer/file handles or reboot to complete removal.",
            "Uninstall ClipShare — Partial Removal",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        ) | Out-Null
    }
}

$result | ConvertTo-Json -Depth 4
if ($remaining.Count -eq 0) { exit 0 } else { exit 1 }
