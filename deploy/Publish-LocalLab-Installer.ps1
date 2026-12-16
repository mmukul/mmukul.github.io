$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$source = Join-Path $PSScriptRoot 'downloads/NextGen-LocalLab-Setup.exe'
if (-not (Test-Path $source)) { throw "Missing $source. Run deploy/Build-LocalLab-Installer.ps1 first." }
$destinationDir = Join-Path $repoRoot 'downloads'
New-Item -ItemType Directory -Force -Path $destinationDir | Out-Null
$destination = Join-Path $destinationDir 'NextGen-LocalLab-Setup.exe'
Copy-Item -LiteralPath $source -Destination $destination -Force
$hash = (Get-FileHash $destination -Algorithm SHA256).Hash
Write-Host "Published website artifact: $destination"
Write-Host "SHA256: $hash"
Write-Host 'Commit and deploy the website root downloads/ directory.'
