# NextGen Local Lab Windows Runner v394

Students initiate enrollment from Student Portal → My Assigned Labs → Set Up My Local Lab. The portal calls `local-lab-runner` with the signed-in student's Supabase session. The Edge Function verifies the session and ownership of an approved individual Local Lab setup job, then issues a single-use enrollment code (15-minute expiry).

## Deploy
1. Ensure `local_lab_setup_jobs`, `local_lab_runner_enrollments`, `local_lab_runners`, and `local_lab_runner_events` exist using the existing v381/v390 SQL migrations.
2. Deploy `supabase/functions/local-lab-runner/index.ts`. `verify_jwt=false` is expected because this function supports both runner-token requests and student requests; student enrollment explicitly validates the Supabase access token using `auth.getUser(accessToken)`. Runner actions require the hashed device token.
3. Publish the Student Portal and the v394 script at `student-portal/downloads/NextGen-LocalLabRunner-v394.ps1`.
4. Admin must approve the individual Local Lab deployment and queue its setup job. Student then starts enrollment from the Student Portal.

## Student execution
Download the script from the Student Portal dialog, open PowerShell in the download folder, and run the exact command displayed by the portal. The publishable/anon key is public; never use a service-role key. The script stores the runner token protected by Windows DPAPI for the current Windows user. Keep the PowerShell session open for heartbeats.

## Current scope
The runner enrolls the Windows device, performs Windows/RAM/disk/virtualization checks, claims the student's active job and reports readiness. It intentionally does not install VirtualBox, Rocky Linux, Vagrant, Ansible or course packages yet. Do not mark a job completed until a signed installer manifest and end-to-end verification are implemented.


### PowerShell launch troubleshooting
Open PowerShell in the directory containing `NextGen-LocalLabRunner-v394.ps1`. The Student Portal generated command uses `Join-Path (Get-Location)` to locate the script and `Test-Path` to fail with a clear message if it is not present. Do not type `.NextGen-LocalLabRunner-v394.ps1`; a relative script path must be resolved from the current folder.


## v403 runner update

Use `NextGen-LocalLabRunner-v403.ps1`. It reuses the existing DPAPI-protected device credential, sends heartbeats and polls the server for a job assigned to this enrolled device.

This release deliberately does not execute package commands or install software. A job is only eligible for claim when an administrator has set `installation_enabled=true` and supplied a non-empty `installation_manifest_version`; the runner still reports that the verified installer bundle is required. Do not manually set these fields until the signed installer bundle and manifest have been reviewed and deployed.

Apply `supabase/migrations/20261204_local_lab_runner_execution_gate_v403.sql`, deploy the `local-lab-runner` Edge Function, then publish the v403 script from the Student Portal.


## v404 VirtualBox detection

The v404 runner checks whether VirtualBox is already installed. It searches the Windows installed-app registry, common Oracle VirtualBox installation paths, and `VBoxManage.exe` on PATH. If found, it reports the version when available. If only an uninstall registry entry exists but the executable is missing, it reports that the installation needs verification. Detection is read-only: it does not install, repair, upgrade or remove VirtualBox.


### v406 VirtualBox behavior

An existing VirtualBox installation satisfies the prerequisite and must be skipped by the installer while remaining lab provisioning continues. If absent, the approved installer must install and verify it first. Runner polling does not claim or fail jobs while the verified installer executor is disabled.
