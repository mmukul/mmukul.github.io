# NextGen Local Lab backend fix v374

This release fixes the missing Local Lab database foundation identified in the supplied v319 source backup and improves HTTP 5xx diagnostics in the Windows runner.

## Changed files

- `supabase/migrations/202612080001_local_lab_executor_v374.sql`
- `supabase/functions/local-lab-runner/index.ts`
- `deploy/local-lab-windows-runner/NextGen-LocalLabRunner-v322.ps1`
- `student-portal/downloads/NextGen-LocalLabRunner-v322.ps1` (byte-identical download copy)

## Apply in this order

1. Back up the Supabase database.
2. Apply the SQL migration under `supabase/migrations/`.
3. Deploy the updated `local-lab-runner` Edge Function.
4. Confirm the tables and RPCs using `supabase/migrations/README-v374-local-lab-executor.md`.
5. Keep installer/executor flags disabled until a test enrollment, signed manifest verification, lease claim/renewal, and guest health reporting pass.
6. Download the updated runner from Student Portal and repeat the bounded preflight.

The runner now extracts the HTTP 5xx response reference ID and prints it in the PowerShell error. Use that ID to find the full server-side diagnostic in Supabase Edge Function logs.

No existing VM, disk, enrollment, queued job, SSH key, or production portal data is deleted or reset by these source changes. The migration does not enable installation flags.
