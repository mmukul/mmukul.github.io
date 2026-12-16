$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$project = Join-Path $repoRoot "installer\NextGen.LocalLab.Setup\NextGen.LocalLab.Setup.csproj"
$publishDir = Join-Path $repoRoot "installer\NextGen.LocalLab.Setup\bin\Release\net8.0-windows\win-x64\publish"
$downloadsDir = Join-Path $repoRoot "downloads"
$exeName = "NextGen-LocalLab-Setup.exe"
$publishedExe = Join-Path $publishDir "NextGen-LocalLab-Setup.exe"
$websiteExe = Join-Path $downloadsDir $exeName

if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) {
    throw "Developer build prerequisite missing: install the .NET 8 SDK on the build machine. Students do not need the SDK."
}
if (-not (Test-Path -LiteralPath $project)) {
    throw "Installer project not found: $project"
}

New-Item -ItemType Directory -Force -Path $downloadsDir | Out-Null
Write-Host "Building the self-contained Windows installer..." -ForegroundColor Cyan
& dotnet publish $project -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true
if ($LASTEXITCODE -ne 0) {
    throw "Installer build failed (dotnet exit code $LASTEXITCODE)."
}
if (-not (Test-Path -LiteralPath $publishedExe)) {
    throw "Build completed but the expected EXE was not found: $publishedExe"
}

Copy-Item -LiteralPath $publishedExe -Destination $websiteExe -Force
$hash = (Get-FileHash -LiteralPath $websiteExe -Algorithm SHA256).Hash
Write-Host ""
Write-Host "Installer created and staged successfully:" -ForegroundColor Green
Write-Host $websiteExe
Write-Host "SHA-256: $hash"
Write-Host ""
Write-Host "Publish the website repository so this file is available at:"
Write-Host "https://nextgendevsecops.in/downloads/NextGen-LocalLab-Setup.exe"
