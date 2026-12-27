# Managed OpenCode Engineering Standards Sync v2
[CmdletBinding()]
param([switch]$Install)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ConfigDir = Join-Path $HOME '.config\opencode'
if ($env:XDG_CONFIG_HOME) { $ConfigDir = Join-Path $env:XDG_CONFIG_HOME 'opencode' }
$SkillDir = Join-Path $ConfigDir 'skills\engineering-standards'
$SkillFile = Join-Path $SkillDir 'SKILL.md'
$InstalledScript = Join-Path $ConfigDir 'sync-engineering-standards.ps1'
$Launcher = Join-Path $ConfigDir 'sync-engineering-standards-hidden.js'
$TaskName = 'OpenCode Engineering Standards Sync'
$SourceUrl = 'https://raw.githubusercontent.com/jon4eg04/usefull/main/codex-bootstrap/skills/engineering-standards/SKILL.md'

function Assert-RegularOrMissing([string]$Path) {
    $Item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($null -ne $Item) {
        if ($Item.PSIsContainer -or ($Item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Unexpected file type, refusing replacement: $Path"
        }
    }
}

function Assert-DirectoryOrMissing([string]$Path) {
    $Item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($null -ne $Item) {
        if (-not $Item.PSIsContainer -or ($Item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Unexpected directory type, refusing to follow: $Path"
        }
    }
}

function Test-SkillFile([string]$Path) {
    $Size = (Get-Item -LiteralPath $Path).Length
    if ($Size -lt 1000 -or $Size -gt 65536) { return $false }
    $Lines = @(Get-Content -LiteralPath $Path -Encoding UTF8)
    return ($Lines.Count -ge 5 -and $Lines[0] -ceq '---' -and
        $Lines -ccontains 'name: engineering-standards' -and
        $Lines -ccontains '# Engineering Standards' -and
        $Lines[-1] -ceq '<!-- engineering-standards:complete -->')
}

function Publish-StagedFile([string]$Staged, [string]$Destination) {
    Assert-RegularOrMissing $Destination
    if (Test-Path -LiteralPath $Destination -PathType Leaf) {
        if ((Get-FileHash -LiteralPath $Staged -Algorithm SHA256).Hash -eq
            (Get-FileHash -LiteralPath $Destination -Algorithm SHA256).Hash) { return }
        # The temporary file is on the same volume; preserve existing file on failure.
        $Backup = $Destination + '.rollback-' + [Guid]::NewGuid().ToString('N')
        [IO.File]::Replace($Staged, $Destination, $Backup)
        Remove-Item -LiteralPath $Backup -Force
    } else {
        [IO.File]::Move($Staged, $Destination)
    }
}

function Sync-Skill {
    Assert-DirectoryOrMissing $ConfigDir
    Assert-DirectoryOrMissing (Join-Path $ConfigDir 'skills')
    Assert-DirectoryOrMissing $SkillDir
    [IO.Directory]::CreateDirectory($SkillDir) | Out-Null
    Assert-RegularOrMissing $SkillFile
    if ((Test-Path -LiteralPath $SkillFile -PathType Leaf) -and -not (Test-SkillFile $SkillFile)) {
        throw 'Existing skill is not a valid managed copy; inspect before replacing.'
    }
    $LockPath = Join-Path $SkillDir '.sync.lock'
    Assert-RegularOrMissing $LockPath
    $Lock = $null
    $Staged = Join-Path $SkillDir ('.sync-' + [Guid]::NewGuid().ToString('N') + '.tmp')
    try {
        # Task Scheduler ignores overlaps; this OS file lock also guards manual runs.
        $Lock = [IO.File]::Open($LockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::Write, [IO.FileShare]::None)
        $Url = $SourceUrl + '?v=' + [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        Invoke-WebRequest -UseBasicParsing -Uri $Url -TimeoutSec 30 -MaximumRedirection 0 -Headers @{'Cache-Control'='no-cache'} -OutFile $Staged
        if (-not (Test-SkillFile $Staged)) { throw 'Downloaded skill failed validation; previous skill retained.' }
        Publish-StagedFile $Staged $SkillFile
    } finally {
        if (Test-Path -LiteralPath $Staged) { Remove-Item -LiteralPath $Staged -Force }
        if ($null -ne $Lock) { $Lock.Dispose() }
    }
}

function Install-SyncTask {
    $PowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $WScript = Join-Path $env:SystemRoot 'System32\wscript.exe'
    if (-not (Test-Path -LiteralPath $WScript -PathType Leaf)) {
        throw 'Windows Script Host is unavailable; cannot install a console-free task.'
    }
    $LegacyArguments = '-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $InstalledScript + '"'
    $Arguments = '//B //NoLogo //E:JScript "' + $Launcher + '"'
    $Task = Get-ScheduledTask -TaskName $TaskName -TaskPath '\' -ErrorAction SilentlyContinue
    $UpgradeAction = $false
    if ($null -ne $Task) {
        $Actions = @($Task.Actions)
        if ($Actions.Count -ne 1) {
            throw "Existing task '$TaskName' has unexpected actions; inspect before replacing."
        }
        $LegacyAction = ($Actions[0].Execute -eq $PowerShell -and $Actions[0].Arguments -ceq $LegacyArguments)
        $HiddenAction = ($Actions[0].Execute -eq $WScript -and $Actions[0].Arguments -ceq $Arguments)
        if (-not ($LegacyAction -or $HiddenAction)) {
            throw "Existing task '$TaskName' does not match the managed task; inspect before replacing."
        }
        $Triggers = @($Task.Triggers)
        if ($Task.State -eq 'Disabled' -or $Triggers.Count -ne 1 -or $Triggers[0].Repetition.Interval -ne 'PT15M') {
            throw "Existing task '$TaskName' has an unexpected trigger; inspect before replacing."
        }
        if ($Task.State -eq 'Running' -or $Task.State -eq 'Queued') {
            throw 'Sync task is active; wait until it finishes and rerun the installer.'
        }
        $UpgradeAction = $LegacyAction
    }
    Assert-RegularOrMissing $InstalledScript
    Assert-RegularOrMissing $Launcher
    $ManagedHeaders = @('# Managed OpenCode Engineering Standards Sync v1', '# Managed OpenCode Engineering Standards Sync v2')
    if ((Test-Path -LiteralPath $InstalledScript -PathType Leaf) -and
        $ManagedHeaders -cnotcontains (Get-Content -LiteralPath $InstalledScript -TotalCount 1)) {
        throw 'Existing sync script is not managed; refusing replacement.'
    }
    if ((Test-Path -LiteralPath $Launcher -PathType Leaf) -and
        (Get-Content -LiteralPath $Launcher -TotalCount 1) -cne '// Managed OpenCode Engineering Standards hidden launcher v1') {
        throw 'Existing launcher is not managed; refusing replacement.'
    }

    Sync-Skill
    $TempScript = Join-Path $ConfigDir ('.sync-script-' + [Guid]::NewGuid().ToString('N') + '.tmp')
    $TempLauncher = Join-Path $ConfigDir ('.sync-launcher-' + [Guid]::NewGuid().ToString('N') + '.tmp')
    try {
        Copy-Item -LiteralPath $PSCommandPath -Destination $TempScript
        # wscript.exe has no console; Run with window style 0 hides the child
        # before it starts and waits so the scheduler receives its exit code.
        $LauncherContent = @'
// Managed OpenCode Engineering Standards hidden launcher v1
var shell = new ActiveXObject("WScript.Shell");
var fso = new ActiveXObject("Scripting.FileSystemObject");
var powershell = fso.BuildPath(shell.ExpandEnvironmentStrings("%SystemRoot%"), "System32\\WindowsPowerShell\\v1.0\\powershell.exe");
var script = fso.BuildPath(fso.GetParentFolderName(WScript.ScriptFullName), "sync-engineering-standards.ps1");
var command = '"' + powershell + '" -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + script + '"';
WScript.Quit(shell.Run(command, 0, true));
'@
        [IO.File]::WriteAllText($TempLauncher, $LauncherContent, [Text.Encoding]::ASCII)
        Publish-StagedFile $TempScript $InstalledScript
        Publish-StagedFile $TempLauncher $Launcher
    } finally {
        if (Test-Path -LiteralPath $TempScript) { Remove-Item -LiteralPath $TempScript -Force }
        if (Test-Path -LiteralPath $TempLauncher) { Remove-Item -LiteralPath $TempLauncher -Force }
    }

    $Action = New-ScheduledTaskAction -Execute $WScript -Argument $Arguments
    if ($null -eq $Task) {
        $Trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 15)
        $Principal = New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Limited
        $Settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 2) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
        Register-ScheduledTask -TaskName $TaskName -TaskPath '\' -Action $Action -Trigger $Trigger -Principal $Principal -Settings $Settings -Description 'Refresh only engineering-standards SKILL.md from GitHub at 15-minute intervals.' | Out-Null
    } elseif ($UpgradeAction) {
        # Upgrade only the old managed action. Preserve schedule and settings.
        Set-ScheduledTask -TaskName $TaskName -TaskPath '\' -Action $Action | Out-Null
    }
    $Actual = Get-ScheduledTask -TaskName $TaskName -TaskPath '\'
    if (@($Actual.Actions).Count -ne 1 -or $Actual.Actions[0].Execute -ne $WScript -or $Actual.Actions[0].Arguments -cne $Arguments) {
        throw 'Task action verification failed.'
    }
    Write-Output "Skill installed: $SkillFile"
    Get-FileHash -LiteralPath $SkillFile -Algorithm SHA256
    Write-Output "Scheduled task: $TaskName (console-free wscript launcher)"
    Write-Output 'Existing OpenCode Global AGENTS Sync task was not changed.'
}

if ($Install) {
    Install-SyncTask
} else {
    Sync-Skill
}
