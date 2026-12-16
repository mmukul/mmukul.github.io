$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$project = Join-Path $repoRoot 'installer/NextGen.LocalLab.Setup/NextGen.LocalLab.Setup.csproj'
$buildOut = Join-Path $PSScriptRoot 'downloads'
New-Item -ItemType Directory -Force -Path $buildOut | Out-Null

$dotnet = Get-Command dotnet -ErrorAction SilentlyContinue
if (-not $dotnet) { throw 'The .NET 8 SDK is required. Install it, reopen PowerShell, and rerun this script.' }
$version = (& dotnet --version).Trim()
if ($LASTEXITCODE -ne 0 -or [version]$version -lt [version]'8.0.100') { throw ".NET 8 SDK required; detected '$version'." }

Write-Host 'Building the single-file Windows x64 installer...' -ForegroundColor Cyan
& dotnet publish $project -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -o $buildOut
if ($LASTEXITCODE -ne 0) { throw "dotnet publish failed with exit code $LASTEXITCODE" }

$exe = Join-Path $buildOut 'NextGen-LocalLab-Setup.exe'
if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw "Build completed but expected installer is missing: $exe" }
$bytes = [System.IO.File]::ReadAllBytes($exe)
if ($bytes.Length -lt 100000 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) { throw 'The generated file is not a valid Windows PE executable (MZ signature/size check failed).' }

Write-Host 'Publishing installer into the website root downloads/ folder...' -ForegroundColor Cyan
& (Join-Path $PSScriptRoot 'Publish-LocalLab-Installer.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Website-root publish step failed.' }

$published = Join-Path $repoRoot 'downloads/NextGen-LocalLab-Setup.exe'
$hash = (Get-FileHash -LiteralPath $published -Algorithm SHA256).Hash
Write-Host ''
Write-Host 'SUCCESS: installer built and copied into the website repository.' -ForegroundColor Green
Write-Host "Build artifact:     $exe"
Write-Host "Website file:       $published"
Write-Host "Public URL:         https://nextgendevsecops.in/downloads/NextGen-LocalLab-Setup.exe"
Write-Host "SHA-256:            $hash"
Write-Host 'NEXT: commit and push the website-root downloads/NextGen-LocalLab-Setup.exe file, then wait for GitHub Pages deployment.' -ForegroundColor Yellow
