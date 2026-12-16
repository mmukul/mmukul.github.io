# Build and publish the single-file Windows Local Lab installer.
# Run from any working directory:
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\deploy\Build-LocalLab-Installer.ps1
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = Split-Path -Parent $PSScriptRoot
$project = Join-Path $repoRoot 'installer/NextGen.LocalLab.Setup/NextGen.LocalLab.Setup.csproj'
$resourceRoot = Join-Path $repoRoot 'installer/NextGen.LocalLab.Setup/Resources'
$runner = Join-Path $resourceRoot 'NextGen-LocalLabRunner.ps1'
$profiles = Join-Path $resourceRoot 'course-resource-profiles.json'
$outDir = Join-Path $PSScriptRoot 'downloads'
$exe = Join-Path $outDir 'NextGen-LocalLab-Setup.exe'

foreach ($required in @($project, $runner, $profiles)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Required installer input is missing: $required"
    }
}
if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) {
    throw '.NET 8 SDK is required. Install the .NET 8 SDK on a Windows x64 build machine, then rerun this script.'
}

New-Item -ItemType Directory -Force -Path $outDir | Out-Null
if (Test-Path -LiteralPath $exe) { Remove-Item -LiteralPath $exe -Force }

Write-Host '[1/4] Restoring installer project...'
dotnet restore $project
if ($LASTEXITCODE -ne 0) { throw "dotnet restore failed with exit code $LASTEXITCODE" }

Write-Host '[2/4] Publishing self-contained Windows x64 installer...'
dotnet publish $project -c Release -r win-x64 --self-contained true `
    -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true `
    -p:EnableCompressionInSingleFile=true -o $outDir
if ($LASTEXITCODE -ne 0) { throw "dotnet publish failed with exit code $LASTEXITCODE" }

Write-Host '[3/4] Validating generated executable...'
if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) {
    throw "Build completed but expected EXE was not generated: $exe"
}
$stream = [System.IO.File]::OpenRead($exe)
try {
    $signature = New-Object byte[] 2
    if ($stream.Read($signature, 0, 2) -ne 2 -or $signature[0] -ne 0x4D -or $signature[1] -ne 0x5A) {
        throw "Generated file is not a Windows PE executable (missing MZ signature): $exe"
    }
} finally { $stream.Dispose() }
if ((Get-Item -LiteralPath $exe).Length -lt 1MB) {
    throw "Generated EXE is unexpectedly small. Check publish output: $exe"
}
$buildHash = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash
Write-Host "Build artifact: $exe"
Write-Host "SHA256: $buildHash"

Write-Host '[4/4] Publishing installer into website root downloads/...'
& (Join-Path $PSScriptRoot 'Publish-LocalLab-Installer.ps1')
if ($LASTEXITCODE -and $LASTEXITCODE -ne 0) { throw 'Publish script failed.' }
Write-Host 'Build and local website-artifact copy completed.'
Write-Host 'Commit and deploy the repository-root downloads/NextGen-LocalLab-Setup.exe file to the website host.'
