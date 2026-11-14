param(
    [string]$TargetPath = (Join-Path (Split-Path $PSScriptRoot -Parent) '..\CodexMenuMeter-Windows.exe')
)
$ErrorActionPreference = 'Stop'
function Get-BinaryHash([string]$Path) {
    $stream = [IO.File]::OpenRead($Path)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '') }
    finally { $stream.Dispose(); $sha.Dispose() }
}
$TargetPath = [IO.Path]::GetFullPath($TargetPath)
if ([IO.Path]::GetFileName($TargetPath) -notin @('CodexMenuMeter.exe', 'CodexMenuMeter-Windows.exe')) {
    throw 'Target must be CodexMenuMeter.exe or CodexMenuMeter-Windows.exe.'
}
if (-not (Test-Path -LiteralPath $TargetPath -PathType Leaf)) {
    throw "Existing installation not found: $TargetPath. Pass -TargetPath for another installation."
}
# Build in a child shell: build.ps1 uses exit.
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'build.ps1') -Test
if ($LASTEXITCODE -ne 0) { throw 'Tests failed; existing installation was not changed.' }
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'build.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Build failed; existing installation was not changed.' }
$source = Join-Path $PSScriptRoot 'build\CodexMenuMeter.exe'
if ($TargetPath -eq $source) { throw 'Installation must be outside the build directory.' }
$staged = "$TargetPath.new"
$backup = "$TargetPath.bak"
if (Test-Path -LiteralPath $staged) { throw "Staging file already exists: $staged" }
$installedHash = Get-BinaryHash $TargetPath
$replaced = $false
$started = $null
$meters = @()
try {
    Copy-Item -LiteralPath $source -Destination $staged
    $allProcesses = @(Get-CimInstance Win32_Process)
    $meters = @($allProcesses | Where-Object { $_.ExecutablePath -eq $TargetPath })
    # Only the target meter and its own CLI children are stopped.
    foreach ($meter in $meters) {
        $children = @($allProcesses | Where-Object { $_.ParentProcessId -eq $meter.ProcessId -and $_.Name -eq 'codex.exe' })
        $process = Get-Process -Id $meter.ProcessId -ErrorAction SilentlyContinue
        if ($process) {
            $process.Kill()
            if (-not $process.WaitForExit(5000)) { throw 'Old meter did not exit.' }
        }
        foreach ($child in $children) {
            Stop-Process -Id $child.ProcessId -Force -ErrorAction SilentlyContinue
        }
    }
    [IO.File]::Replace($staged, $TargetPath, $backup)
    $replaced = $true
    if ((Get-BinaryHash $TargetPath) -ne (Get-BinaryHash $source)) {
        throw 'Installed executable hash does not match the build.'
    }
    $started = Start-Process -FilePath $TargetPath -WindowStyle Hidden -PassThru
    if ($started.WaitForExit(5000)) { throw 'New meter exited during startup (another installation may be running).' }
    Write-Output "UPDATED: $TargetPath"
    Write-Output "BACKUP:  $backup"
    Write-Output "SHA256:  $(Get-BinaryHash $TargetPath)"
} catch {
    if ($started -and -not $started.HasExited) { $started.Kill(); $started.WaitForExit() }
    if ($replaced) {
        Copy-Item -LiteralPath $backup -Destination $TargetPath -Force
        if ((Get-BinaryHash $TargetPath) -ne $installedHash) { throw 'Rollback hash mismatch.' }
    }
    if ($meters.Count -gt 0) { Start-Process -FilePath $TargetPath -WindowStyle Hidden }
    throw
} finally {
    if (Test-Path -LiteralPath $staged) { Remove-Item -LiteralPath $staged }
}
