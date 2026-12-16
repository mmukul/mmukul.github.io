$ErrorActionPreference = "Stop"

# Run from any working directory; all paths are anchored to this repository.
$repoRoot = Split-Path -Parent $PSScriptRoot
$project = Join-Path $repoRoot "installer\NextGen.LocalLab.Setup\NextGen.LocalLab.Setup.csproj"
$publishDir = Join-Path $repoRoot "installer\NextGen.LocalLab.Setup\bin\Release\net8.0-windows\win-x64\publish"
$downloadsDir = Join-Path $repoRoot "downloads"
$exeName = "NextGen-LocalLab-Setup.exe"
$publishedExe = Join-Path $publishDir $exeName
$websiteExe = Join-Path $downloadsDir $exeName

if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) {
    throw "The .NET 8 SDK is required on the maintainer build machine only. It is not required on student computers."
}
if (-not (Test-Path -LiteralPath $project -PathType Leaf)) {
    throw "Installer project not found: $project"
}

New-Item -ItemType Directory -Force -Path $downloadsDir | Out-Null
if (Test-Path -LiteralPath $publishDir) {
    Remove-Item -LiteralPath $publishDir -Recurse -Force
}

Write-Host "Building the self-contained Windows x64 installer..." -ForegroundColor Cyan
& dotnet publish $project `
    --configuration Release `
    --runtime win-x64 `
    --self-contained true `
    --output $publishDir `
    -p:PublishSingleFile=true `
    -p:IncludeNativeLibrariesForSelfExtract=true `
    -p:EnableCompressionInSingleFile=true
if ($LASTEXITCODE -ne 0) {
    throw "dotnet publish failed with exit code $LASTEXITCODE."
}
if (-not (Test-Path -LiteralPath $publishedExe -PathType Leaf)) {
    $found = Get-ChildItem -LiteralPath $publishDir -Filter "*.exe" -File -ErrorAction SilentlyContinue |
        Select-Object -ExpandProperty Name
    throw "Expected $exeName was not produced. EXE files found: $($found -join ', '). Check AssemblyName in the project file."
}

$bytes = [System.IO.File]::ReadAllBytes($publishedExe)
if ($bytes.Length -lt 1MB) {
    throw "The generated EXE is only $($bytes.Length) bytes; refusing to stage an incomplete installer."
}
if ($bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) {
    throw "The generated file does not have a valid Windows PE MZ signature."
}

# Stage exactly one canonical installer in the website's static downloads folder.
Copy-Item -LiteralPath $publishedExe -Destination $websiteExe -Force
$staged = Get-Item -LiteralPath $websiteExe
if ($staged.Length -ne $bytes.Length) {
    throw "Staged EXE size mismatch. Website file was not validated."
}
$sha256 = (Get-FileHash -LiteralPath $websiteExe -Algorithm SHA256).Hash

Write-Host "SUCCESS: installer built and staged." -ForegroundColor Green
Write-Host "Website file: $websiteExe"
Write-Host "Size: $($staged.Length) bytes"
Write-Host "SHA-256: $sha256"
Write-Host "Next: publish the repository containing downloads\$exeName."
Write-Host "URL: https://nextgendevsecops.in/downloads/$exeName"
