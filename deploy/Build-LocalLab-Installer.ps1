\
# Build the single-file Windows Local Lab installer and prepare both download copies.
# Run from any working directory on Windows with the .NET 8 SDK installed.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = Split-Path -Parent $PSScriptRoot
$project = Join-Path $repoRoot 'installer/NextGen.LocalLab.Setup/NextGen.LocalLab.Setup.csproj'
$resourceRoot = Join-Path $repoRoot 'installer/NextGen.LocalLab.Setup/Resources'
$runner = Join-Path $resourceRoot 'NextGen-LocalLabRunner.ps1'
$profiles = Join-Path $resourceRoot 'course-resource-profiles.json'
$outDir = Join-Path $PSScriptRoot 'downloads'
$exeName = 'NextGen-LocalLab-Setup.exe'
$exe = Join-Path $outDir $exeName

foreach ($required in @($project, $runner, $profiles)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Required installer input is missing: $required"
    }
}
if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) {
    throw '.NET 8 SDK is required. Install it or use the GitHub Actions workflow: Actions > Build and publish Local Lab installer > Run workflow.'
}
$version = (& dotnet --version).Trim()
if ($LASTEXITCODE -ne 0 -or $version -notmatch '^8\.') {
    throw "This installer targets .NET 8. Detected SDK version: $version"
}

New-Item -ItemType Directory -Force -Path $outDir | Out-Null
if (Test-Path -LiteralPath $exe) { Remove-Item -LiteralPath $exe -Force }

Write-Host '[1/3] Restoring installer project...'
& dotnet restore $project
if ($LASTEXITCODE -ne 0) { throw "dotnet restore failed with exit code $LASTEXITCODE" }

Write-Host '[2/3] Publishing self-contained Windows x64 installer...'
& dotnet publish $project -c Release -r win-x64 --self-contained true `
    -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true `
    -p:EnableCompressionInSingleFile=true -o $outDir
if ($LASTEXITCODE -ne 0) { throw "dotnet publish failed with exit code $LASTEXITCODE" }

Write-Host '[3/3] Validating and copying installer...'
if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) {
    throw "Build completed but expected EXE was not generated: $exe"
}
$info = Get-Item -LiteralPath $exe
if ($info.Length -lt 1MB) { throw "Generated EXE is unexpectedly small ($($info.Length) bytes)." }
$stream = [System.IO.File]::OpenRead($exe)
try {
    $signature = New-Object byte[] 2
    if ($stream.Read($signature, 0, 2) -ne 2 -or $signature[0] -ne 0x4D -or $signature[1] -ne 0x5A) {
        throw "Generated file is not a Windows PE executable (missing MZ signature): $exe"
    }
} finally { $stream.Dispose() }

$websiteDir = Join-Path $repoRoot 'downloads'
New-Item -ItemType Directory -Force -Path $websiteDir | Out-Null
$websiteExe = Join-Path $websiteDir $exeName
Copy-Item -LiteralPath $exe -Destination $websiteExe -Force
$sourceHash = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash
$websiteHash = (Get-FileHash -LiteralPath $websiteExe -Algorithm SHA256).Hash
if ($sourceHash -ne $websiteHash) { throw 'SHA-256 mismatch after copying to website downloads/.' }

Write-Host "Build artifact: $exe"
Write-Host "Website artifact: $websiteExe"
Write-Host "Size: $($info.Length) bytes"
Write-Host "SHA256: $sourceHash"
Write-Host 'Commit and push both generated EXE files, or use the included GitHub Actions workflow to build and commit them automatically.'
