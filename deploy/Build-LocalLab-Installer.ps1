$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$project = Join-Path $repoRoot 'installer/NextGen.LocalLab.Setup/NextGen.LocalLab.Setup.csproj'
$outDir = Join-Path $PSScriptRoot 'downloads'
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) { throw '.NET 8 SDK is required.' }
dotnet publish $project -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -o $outDir
if ($LASTEXITCODE -ne 0) { throw "dotnet publish failed: $LASTEXITCODE" }
$exe = Join-Path $outDir 'NextGen-LocalLab-Setup.exe'
if (-not (Test-Path $exe)) { throw "Expected installer missing: $exe" }
Write-Host "Built: $exe"
Write-Host "SHA256: $((Get-FileHash $exe -Algorithm SHA256).Hash)"
