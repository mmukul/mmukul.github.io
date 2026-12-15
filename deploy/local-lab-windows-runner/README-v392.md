# NextGen Local Lab — Consolidated Release v392.33

## Release changes
- Runner version is v392.33.
- VirtualBox DVD attachment detects an existing SATA controller and uses an available optical port; if required, it creates and verifies a SATA controller. It does not assume an `IDE Controller` exists or replace an occupied medium.
- Runner logs its executing script path and SHA-256 at startup (`RUNNER_IDENTITY`).
- Each polling cycle clears stale job and lease state before heartbeat/claim processing, preventing a failed claim from reusing a previous job lease.
- Student Portal's embedded runner payload and SHA-256 integrity value are synchronized with the standalone runner.

## Student workflow
1. Admin approves the Local Lab request and assigns the lab.
2. Student selects **Connect & Setup** or **Reconnect & Setup** in Student Portal.
3. Student downloads and opens the setup handoff on the same Windows computer.
4. The handoff extracts the embedded runner, verifies its SHA-256, and starts enrollment using the existing device identity.
5. The runner performs host checks, claims only an approved/consented job, renews its active lease, provisions Rocky Linux and reports progress.

Browsers cannot silently execute local programs. The student must explicitly open the downloaded setup file.

## Deploy together
1. Publish the repository-root website files, including `student-portal/index.html` and `deploy/local-lab-windows-runner/NextGen-LocalLabRunner.ps1`.
2. Deploy the matching `supabase/functions/local-lab-runner/index.ts` and `supabase/functions/lab-control/index.ts` from the same project source.
3. Review and apply only the required database migrations after checking the live schema and taking a backup.
4. Verify the stable runner URL returns HTTP 200 and PowerShell source, not HTML.
5. Verify Student Portal's embedded runner SHA-256 equals the standalone runner SHA-256.
6. Confirm the runner log reports `RUNNER_IDENTITY version=v392.33` before provisioning.

## Course resources
Course CPU, RAM, disk and package settings remain in `course-resource-profiles.json` and the signed manifest. No course resource profile or signed manifest values were changed in this release.

## Safety
- Existing device identity is reused on reconnect; do not reset registration merely to update the runner.
- Signed manifest verification, student consent, enrollment, authentication, lease ownership and completion health checks remain enabled.
- Existing VMs, disks, SSH keys and artifacts must not be deleted or recreated.
- Preserve the confirmed v374 Rocky Linux 10.3 BIOS/MBR + automatic LVM installer baseline.
- This release does not alter Admin Portal data-loading behavior or the optional VPS agent.

## Validation limits
Package ZIP integrity, embedded payload equality, SHA-256 synchronization, JSON parsing and source-level assertions are checked during packaging. Windows PowerShell execution, Deno type-checking, Supabase deployment and live VirtualBox provisioning remain target-environment acceptance tests.
