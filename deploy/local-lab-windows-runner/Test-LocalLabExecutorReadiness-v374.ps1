[CmdletBinding()]
param(
    [switch]$CheckSupabaseSecretNames
)
$ErrorActionPreference = 'Stop'
$repoRoot = (Get-Location).Path
$functionPath = Join-Path $repoRoot 'supabase/functions/local-lab-runner/index.ts'
$runnerPath = Join-Path $repoRoot 'deploy/local-lab-windows-runner/NextGen-LocalLabRunner-v340.ps1'
$manifestPath = Join-Path $repoRoot 'deploy/local-lab-windows-runner/manifest-template-v374.json'
$migrationsPath = Join-Path $repoRoot 'supabase/migrations'
$requiredSecrets = @(
    'LOCAL_LAB_INSTALLER_ENABLED',
    'LOCAL_LAB_EXECUTOR_V1_READY',
    'LOCAL_LAB_MANIFEST_SIGNING_PRIVATE_KEY',
    'LOCAL_LAB_INSTALL_MANIFEST_JSON'
)
$failed = $false
function Result([string]$Name, [bool]$Passed, [string]$Detail) {
    $color = if ($Passed) { 'Green' } else { 'Red' }
    $state = if ($Passed) { 'PASS' } else { 'BLOCK' }
    Write-Host ("[{0}] {1}: {2}" -f $state,$Name,$Detail) -ForegroundColor $color
    if (-not $Passed) { $script:failed = $true }
}

Write-Host 'NextGen Local Lab v374 executor readiness check' -ForegroundColor Cyan
Write-Host 'Read-only validation. This script never changes secrets, deploys functions, runs migrations, or claims jobs.' -ForegroundColor Yellow

if (-not (Test-Path -LiteralPath $functionPath -PathType Leaf)) { Result 'Edge Function source' $false "Missing: $functionPath"; exit 2 }
if (-not (Test-Path -LiteralPath $runnerPath -PathType Leaf)) { Result 'Windows runner' $false "Missing: $runnerPath"; exit 2 }
if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { Result 'Manifest template' $false "Missing: $manifestPath"; exit 2 }

$fn = Get-Content -LiteralPath $functionPath -Raw
$runner = Get-Content -LiteralPath $runnerPath -Raw
Result 'Edge Function claim gate' ($fn.Contains('LOCAL_LAB_INSTALLER_ENABLED') -and $fn.Contains('LOCAL_LAB_EXECUTOR_V1_READY')) 'Both readiness flags are enforced before job claim.'
Result 'Lease-aware claim RPC reference' ($fn.Contains('claim_local_lab_setup_job_v436')) 'Edge Function references claim_local_lab_setup_job_v436.'
Result 'Runner lease protocol' ($runner.Contains('lease_update') -and $runner.Contains('lease_token')) 'Runner contains lease renewal/update handling.'
Result 'Runner signed manifest handling' ($runner.Contains('signature') -and $runner.Contains('manifest')) 'Runner contains manifest/signature handling references.'

$migrationFiles = @()
if (Test-Path -LiteralPath $migrationsPath -PathType Container) {
    $migrationFiles = @(Get-ChildItem -LiteralPath $migrationsPath -Filter '*.sql' -File -Recurse)
}
$rpcMigration = $migrationFiles | Where-Object { (Get-Content -LiteralPath $_.FullName -Raw) -match 'claim_local_lab_setup_job_v436' }
Result 'Database claim RPC migration' ($null -ne $rpcMigration) $(if ($rpcMigration) { ($rpcMigration | ForEach-Object Name) -join ', ' } else { 'BLOCKER: no checked-in SQL migration defining claim_local_lab_setup_job_v436 was found. Do not enable executor flags.' })

try {
    $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json -ErrorAction Stop
    $isTemplate = (($manifest.guest_vm.provisioning_iso_url -match 'REPLACE|example|YOUR') -or ($manifest.guest_vm.provisioning_iso_sha256 -notmatch '^[a-fA-F0-9]{64}$'))
    Result 'Manifest JSON syntax' $true 'JSON parses successfully.'
    Result 'Manifest production values' (-not $isTemplate) $(if ($isTemplate) { 'Template placeholders remain; configure a verified ISO URL and SHA-256 privately in Supabase.' } else { 'ISO URL and SHA-256 fields look populated; perform independent checksum verification.' })
} catch { Result 'Manifest JSON syntax' $false $_.Exception.Message }

if ($CheckSupabaseSecretNames) {
    $cli = Get-Command supabase -ErrorAction SilentlyContinue
    if (-not $cli) { Result 'Supabase CLI' $false 'Install Supabase CLI and link the intended project.' }
    else {
        $secretOutput = & supabase secrets list 2>&1 | Out-String
        $secretExit = $LASTEXITCODE
        if ($secretExit -ne 0) { Result 'Supabase secret-name listing' $false 'Could not list secret names. Ensure the intended project is linked and CLI is authenticated.' }
        else {
            foreach ($secret in $requiredSecrets) {
                $found = $secretOutput -match [regex]::Escape($secret)
                Result "Secret name: $secret" $found $(if ($found) { 'Name is present (value is intentionally not displayed or verified).' } else { 'Name is missing.' })
            }
        }
    }
} else {
    Write-Host 'Secret-name check skipped. Re-run with -CheckSupabaseSecretNames after linking the intended Supabase project.' -ForegroundColor DarkCyan
}

Write-Host ''
if ($failed) {
    Write-Host 'EXECUTOR NOT READY. Keep LOCAL_LAB_INSTALLER_ENABLED=false and LOCAL_LAB_EXECUTOR_V1_READY=false.' -ForegroundColor Red
    Write-Host 'Resolve every BLOCK result, deploy the matching SQL migration and Edge Function, then repeat end-to-end acceptance before enabling either flag.' -ForegroundColor Yellow
    exit 1
}
Write-Host 'Static readiness checks passed. This is not runtime acceptance and does not authorize enabling executor flags.' -ForegroundColor Green
