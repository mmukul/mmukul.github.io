$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$project = Join-Path $repoRoot "installer\NextGen.LocalLab.Setup\NextGen.LocalLab.Setup.csproj"
$publishDir = Join-Path $repoRoot "installer\NextGen.LocalLab.Setup\bin\Release\net8.0-windows\win-x64\publish"
$downloadsDir = Join-Path $repoRoot "downloads"
$exeName = "NextGen-LocalLab-Setup.exe"
$publishedExe = Join-Path $publishDir $exeName
$websiteExe = Join-Path $downloadsDir $exeName

if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) {
    throw "The maintainer build machine needs the .NET 8 SDK. Students do not need .NET."
}
if (-not (Test-Path -LiteralPath $project -PathType Leaf)) {
    throw "Installer project not found: $project"
}

# Use one explicit output directory so the build and copy paths cannot drift.
if (Test-Path -LiteralPath $publishDir) {
    Remove-Item -LiteralPath $publishDir -Recurse -Force
}
New-Item -ItemType Directory -Force -Path $publishDir, $downloadsDir | Out-Null

Write-Host "Publishing the self-contained Windows x64 installer..." -ForegroundColor Cyan
& dotnet publish $project -c Release -r win-x64 --self-contained true `
    -p:PublishSingleFile=true `
    -p:IncludeNativeLibrariesForSelfExtract=true `
    -p:EnableCompressionInSingleFile=true `
    -o $publishDir
if ($LASTEXITCODE -ne 0) {
    throw "Installer build failed (dotnet exit code $LASTEXITCODE)."
}
if (-not (Test-Path -LiteralPath $publishedExe -PathType Leaf)) {
    throw "Build did not produce the expected installer: $publishedExe"
}

$file = Get-Item -LiteralPath $publishedExe
if ($file.Length -lt 1MB) {
    throw "The generated installer is unexpectedly small ($($file.Length) bytes). Refusing to publish it."
}
$stream = [System.IO.File]::OpenRead($publishedExe)
try {
    $reader = New-Object System.IO.BinaryReader($stream)
    $signature = [System.Text.Encoding]::ASCII.GetString($reader.ReadBytes(2))
} finally {
    if ($reader) { $reader.Dispose() } else { $stream.Dispose() }
}
if ($signature -ne "MZ") {
    throw "The generated file is not a valid Windows executable (missing MZ signature)."
}

Copy-Item -LiteralPath $publishedExe -Destination $websiteExe -Force
$staged = Get-Item -LiteralPath $websiteExe
if ($staged.Length -ne $file.Length) {
    throw "The staged website installer size does not match the published build."
}
$hash = (Get-FileHash -LiteralPath $websiteExe -Algorithm SHA256).Hash

Write-Host ""
Write-Host "Installer built and staged successfully." -ForegroundColor Green
Write-Host "File: $websiteExe"
Write-Host "Size: $($staged.Length) bytes"
Write-Host "SHA-256: $hash"
Write-Host ""
Write-Host "Publish the website repository, then verify this URL returns HTTP 200 and the EXE:"
Write-Host "https://nextgendevsecops.in/downloads/NextGen-LocalLab-Setup.exe"
