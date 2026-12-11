[CmdletBinding()]
param(
    [switch]$DeployFunction,
    [switch]$ConfirmExecutorFlagsDisabled
)
$ErrorActionPreference = 'Stop'

function Assert-File([string]$Path, [string]$Purpose) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Required $Purpose file not found: $Path"
    }
}

$repoRoot = (Get-Location).Path
$functionFile = Join-Path $repoRoot 'supabase/functions/local-lab-runner/index.ts'
$migrationFile = Join-Path $repoRoot 'supabase/migrations/202612060001_local_lab_v319_reconciliation.sql'
$runnerFile = Join-Path $repoRoot 'deploy/local-lab-windows-runner/NextGen-LocalLabRunner-v321.ps1'
$manifestFile = Join-Path $repoRoot 'deploy/local-lab-windows-runner/manifest-template-v321.json'

Assert-File $functionFile 'Local Lab Edge Function'
Assert-File $migrationFile 'Local Lab SQL migration'
Assert-File $runnerFile 'Windows runner'
Assert-File $manifestFile 'manifest template'

$cli = Get-Command supabase -ErrorAction SilentlyContinue
if (-not $cli) { throw 'Supabase CLI was not found. Install it and authenticate before continuing.' }
Write-Host 'Supabase CLI:' -ForegroundColor Cyan
supabase --version
if ($LASTEXITCODE -ne 0) { throw 'Could not read Supabase CLI version.' }

try {
    $manifest = Get-Content -LiteralPath $manifestFile -Raw | ConvertFrom-Json -ErrorAction Stop
} catch {
    throw "Manifest template is not valid JSON: $($_.Exception.Message)"
}
if ($manifest.schema_version -ne '1' -or $null -eq $manifest.guest_vm) {
    throw 'Manifest template must use schema_version 1 and include guest_vm.'
}
if ([string]$manifest.guest_vm.provisioning_iso_url -match 'REPLACE' -or
    [string]$manifest.guest_vm.provisioning_iso_sha256 -notmatch '^[a-fA-F0-9]{64}$') {
    Write-Warning 'The checked-in manifest is a template, not a deployable production manifest. Configure the verified Rocky Linux ISO URL and SHA-256 privately in Supabase secrets. v321 generates Kickstart locally; no kickstart_url or external ks.cfg hosting is required.'
}

Write-Host ''
Write-Host 'Pre-deployment checks passed:' -ForegroundColor Green
Write-Host ' - Local Lab Edge Function and SQL migration are present.'
Write-Host ' - Windows runner is present.'
Write-Host ' - Manifest template parses as JSON.'
Write-Host ' - Local Kickstart generation is used; no external Kickstart URL is required.'
Write-Host ' - This script does not print, change, or enable Supabase secrets.'
Write-Host ''
Write-Host 'Before deployment, verify in Supabase Edge Function Secrets that:' -ForegroundColor Yellow
Write-Host ' LOCAL_LAB_INSTALLER_ENABLED=false'
Write-Host ' LOCAL_LAB_EXECUTOR_V1_READY=false'
Write-Host ' Also verify the signing key and validated manifest are configured privately.'

if (-not $DeployFunction) {
    Write-Host ''
    Write-Host 'Validation only. To deploy the Edge Function after linking the intended project, rerun with -DeployFunction -ConfirmExecutorFlagsDisabled.' -ForegroundColor Cyan
    exit 0
}
if (-not $ConfirmExecutorFlagsDisabled) {
    throw 'Deployment blocked. Verify both executor flags are false, then explicitly pass -ConfirmExecutorFlagsDisabled.'
}

Write-Warning 'This deploys only the Local Lab Edge Function. It does not apply SQL migrations or enable executor secrets.'
$answer = Read-Host 'Deploy local-lab-runner to the currently linked Supabase project? Type DEPLOY to continue'
if ($answer -cne 'DEPLOY') { throw 'Deployment cancelled.' }

supabase functions deploy local-lab-runner
if ($LASTEXITCODE -ne 0) { throw 'Supabase Edge Function deployment failed. Keep executor flags disabled and inspect CLI output.' }
Write-Host 'Local Lab Edge Function deployment command completed. Verify deployment and function logs in Supabase.' -ForegroundColor Green
