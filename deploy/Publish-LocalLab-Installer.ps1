$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$source = Join-Path $PSScriptRoot 'downloads/NextGen-LocalLab-Setup.exe'
if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "Installer build artifact not found: $source. Run .\deploy\Build-LocalLab-Installer.ps1 first." }
$sourceBytes = [System.IO.File]::ReadAllBytes($source)
if ($sourceBytes.Length -lt 100000 -or $sourceBytes[0] -ne 0x4D -or $sourceBytes[1] -ne 0x5A) { throw "Source file is not a valid Windows executable: $source" }
$destinationDir = Join-Path $repoRoot 'downloads'
New-Item -ItemType Directory -Force -Path $destinationDir | Out-Null
$destination = Join-Path $destinationDir 'NextGen-LocalLab-Setup.exe'
Copy-Item -LiteralPath $source -Destination $destination -Force
$sourceHash = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
$destHash = (Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash
if ($sourceHash -ne $destHash) { throw 'Published website file hash does not match the build artifact.' }
Write-Host 'Installer copied and verified in website root:' -ForegroundColor Green
Write-Host $destination
Write-Host "SHA256: $destHash"
Write-Host 'Commit and push the website-root downloads/ directory. The script cannot publish to GitHub Pages until the repository change is pushed.' -ForegroundColor Yellow
