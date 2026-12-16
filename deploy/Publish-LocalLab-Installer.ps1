# Copy the built installer from deploy/downloads into the website root downloads/.
# This prepares the static-site artifact; it does not push/deploy the website by itself.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = Split-Path -Parent $PSScriptRoot
$source = Join-Path $PSScriptRoot 'downloads/NextGen-LocalLab-Setup.exe'
$destinationDir = Join-Path $repoRoot 'downloads'
$destination = Join-Path $destinationDir 'NextGen-LocalLab-Setup.exe'

if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
    throw "Installer is not built yet: $source. Run .\deploy\Build-LocalLab-Installer.ps1 first."
}
$sourceInfo = Get-Item -LiteralPath $source
if ($sourceInfo.Length -lt 1MB) {
    throw "Installer source is unexpectedly small ($($sourceInfo.Length) bytes): $source"
}
$stream = [System.IO.File]::OpenRead($source)
try {
    $signature = New-Object byte[] 2
    if ($stream.Read($signature, 0, 2) -ne 2 -or $signature[0] -ne 0x4D -or $signature[1] -ne 0x5A) {
        throw "Source is not a valid Windows executable (missing MZ signature): $source"
    }
} finally { $stream.Dispose() }

New-Item -ItemType Directory -Force -Path $destinationDir | Out-Null
Copy-Item -LiteralPath $source -Destination $destination -Force

$sourceHash = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
$destinationHash = (Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash
if ($sourceHash -ne $destinationHash) {
    throw 'SHA-256 mismatch after copying installer into website root downloads/.'
}
Write-Host "Deployment artifact prepared: $destination"
Write-Host "Size: $((Get-Item -LiteralPath $destination).Length) bytes"
Write-Host "SHA256: $destinationHash"
Write-Host 'Next: commit/push the repository-root downloads/ folder and wait for the website deployment.'
