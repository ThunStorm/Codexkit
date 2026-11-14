param(
    [string]$TargetPath = (Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) '..\CodexMenuMeter-Windows.exe'),
    [switch]$RestartDesktop
)
$ErrorActionPreference = 'Stop'
$TargetPath = [IO.Path]::GetFullPath($TargetPath)
$build = Join-Path (Split-Path $PSScriptRoot -Parent) 'build'
$log = Join-Path $build ('lifecycle-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')
$desktop = Get-CimInstance Win32_Process -Filter "Name='ChatGPT.exe'" |
    Where-Object { $_.ExecutablePath -like '*\WindowsApps\OpenAI.Codex_*' } | Select-Object -First 1
if (-not $desktop) { throw 'Start official Codex before verification.' }
$probeExe = Join-Path $build 'LifecycleProbe.exe'
& C:/Windows/Microsoft.NET/Framework64/v4.0.30319/csc.exe /nologo /target:exe /out:$probeExe /reference:System.Windows.Forms.dll /reference:System.Drawing.dll (Join-Path $PSScriptRoot 'LifecycleProbe.cs')
if ($LASTEXITCODE -ne 0) { throw 'Probe compilation failed.' }
$processes = @(Get-CimInstance Win32_Process)
foreach ($meter in @($processes | Where-Object { $_.ExecutablePath -eq $TargetPath })) {
    Stop-Process -Id $meter.ProcessId -Force
    foreach ($child in @($processes | Where-Object { $_.ParentProcessId -eq $meter.ProcessId -and $_.Name -eq 'codex.exe' })) {
        Stop-Process -Id $child.ProcessId -Force -ErrorAction SilentlyContinue
    }
}
$probe = $null
try {
    $probe = Start-Process -FilePath $probeExe -ArgumentList @(('"' + $TargetPath + '"'), ('"' + $log + '"')) -WindowStyle Hidden -PassThru
    $deadline = (Get-Date).AddMinutes(3)
    $relaunched = $false
    $stopped = $false
    while (-not $probe.HasExited -and (Get-Date) -lt $deadline) {
        if ($RestartDesktop -and -not $stopped -and (Test-Path -LiteralPath $log) -and
            (Get-Content -LiteralPath $log -Raw) -match 'READY:') {
            $stopped = $true
            Get-CimInstance Win32_Process -Filter "Name='ChatGPT.exe'" |
                Where-Object { $_.ExecutablePath -like '*\WindowsApps\OpenAI.Codex_*' } |
                ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
            Start-Sleep -Seconds 8
            Start-Process -FilePath $desktop.ExecutablePath -WindowStyle Hidden
            $relaunched = $true
        }
        if (-not $relaunched -and (Test-Path -LiteralPath $log) -and
            (Get-Content -LiteralPath $log -Raw) -match 'HIDDEN:') {
            # Leave the desktop absent for multiple production polling intervals.
            Start-Sleep -Seconds 6
            Start-Process -FilePath $desktop.ExecutablePath -WindowStyle Hidden
            $relaunched = $true
        }
        Start-Sleep -Seconds 1
    }
    if (-not $probe.HasExited) { throw "Verification timed out. Log: $log" }
    if ($probe.ExitCode -ne 0) { throw "Verification failed. Log: $log" }
    Get-Content -LiteralPath $log
} finally {
    if ($probe -and -not $probe.HasExited) { Stop-Process -Id $probe.Id -Force }
    if ($stopped -and -not $relaunched) { Start-Process -FilePath $desktop.ExecutablePath -WindowStyle Hidden }
    Start-Process -FilePath $TargetPath -WindowStyle Hidden
}
