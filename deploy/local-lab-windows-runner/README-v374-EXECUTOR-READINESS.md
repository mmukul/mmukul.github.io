# v374 Local Lab executor readiness — safe activation gate

## Current finding from the supplied repository backup

The screenshot shows that Windows host preflight and the temporary VirtualBox VM capability test passed. The runner is correctly paused because both `LOCAL_LAB_INSTALLER_ENABLED` and `LOCAL_LAB_EXECUTOR_V1_READY` are false.

A source review found an additional deployment dependency that must be resolved before activation: `supabase/functions/local-lab-runner/index.ts` calls the database RPC `claim_local_lab_setup_job_v436`, but the supplied repository snapshot contains no checked-in SQL migration defining that RPC. The referenced `supabase/migrations/` directory is absent from this backup. This does not prove the function is absent from the live database; it means the backup cannot establish that the required database implementation is version-controlled and reproducible.

## Required sequence

1. Keep both executor flags set to `false`.
2. Recover or author and review the SQL migration that defines `claim_local_lab_setup_job_v436` and all lease-related columns/constraints it uses. Do not invent or apply a partial migration against production.
3. Confirm the migration is applied to the intended Supabase project and that its function signature matches the Edge Function call (`p_runner_id`, `p_device_id`, `p_lease_seconds`).
4. Confirm the deployed `local-lab-runner` Edge Function is the same source revision as the repository.
5. Validate the signed manifest: real HTTPS Rocky Linux ISO URL, independently verified SHA-256, valid PKCS#8 signing key, and valid per-course guest package lists. Do not use the checked-in template as a production manifest.
6. Run the read-only checker from the repository root:

   ```powershell
   .\deploy\local-lab-windows-runner\Test-LocalLabExecutorReadiness-v374.ps1 -CheckSupabaseSecretNames
   ```

   The script displays secret names only; it never prints secret values or changes configuration.
7. Complete a controlled end-to-end test with a new test job and a fresh test VM. Verify lease renewal, manifest signature verification, installer execution, guest package checks, health report, failure/rollback behavior, and final `Lab Ready` status.
8. Only after all checks pass, an authorized administrator may manually set both flags to `true`. This package intentionally does not enable them.

## Safety guarantees

- No automatic secret changes, function deployments, SQL migrations, job claims, or VM operations.
- Existing queued jobs, runner registrations, VMs, virtual disks, SSH keys, logs, and student data must be preserved.
- Do not set `LOCAL_LAB_EXECUTOR_V1_READY=true` merely to clear the current message. The flag represents validated executor readiness, not a UI toggle.

## Current status

**Blocked pending database migration verification and end-to-end executor acceptance.** The screenshot's Windows/VirtualBox preflight success is valid, but it is not proof that the signed executor is ready.
