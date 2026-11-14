$ErrorActionPreference = 'Stop'
$project = Split-Path $PSScriptRoot -Parent
$testDir = Join-Path $project ('build\update-check-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testDir | Out-Null
$target = Join-Path $testDir 'CodexMenuMeter.exe'
Copy-Item -LiteralPath (Join-Path $project 'dist\CodexMenuMeter.exe') -Destination $target
# A PE overlay gives the old binary a distinct hash without invalidating it.
$stream = [IO.File]::OpenWrite($target)
try { $stream.Position = $stream.Length; $stream.WriteByte(42) } finally { $stream.Dispose() }
$before = (Get-FileHash -LiteralPath $target).Hash
# A real meter must already hold the single-instance mutex, forcing startup failure.
if (-not (Get-Process -Name CodexMenuMeter-Windows -ErrorAction SilentlyContinue)) { throw 'Start the installed meter first.' }
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $project 'update.ps1') -TargetPath $target
if ($LASTEXITCODE -eq 0) { throw 'Expected startup failure from the single-instance mutex.' }
if ((Get-FileHash -LiteralPath $target).Hash -ne $before) { throw 'Rollback did not restore the original binary.' }
if (Test-Path -LiteralPath "$target.new") { throw 'Staging file was not cleaned up.' }
Write-Output "PASS: failed startup restored the old executable and cleaned staging. Evidence: $testDir"
