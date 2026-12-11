# NextGen Local Lab — Consolidated Release v392.0

## Student workflow
1. Admin approves the Local Lab request and assigns the lab.
2. Student selects **Connect & Setup** or **Reconnect & Setup** in Student Portal.
3. Student downloads one short-lived `NextGen-LocalLab-Setup.cmd` handoff and opens it on the same Windows computer.
4. The handoff downloads the stable runner URL, checks that it received the actual PowerShell script (not an HTML 404), and starts enrollment using the existing device ID.
5. The runner performs host checks, claims only an approved/consented job, renews its lease, provisions Rocky Linux and reports progress to Student Portal/Admin Portal.

Browsers cannot silently execute local programs. The student must explicitly open the downloaded CMD file. No manual PowerShell command or code copy/paste is required.

## Stable runner URL
`https://nextgendevsecops.in/deploy/local-lab-windows-runner/NextGen-LocalLabRunner.ps1`

The ZIP is structured with repository-root folders (`student-portal/`, `admin-portal/`, `deploy/`, `supabase/`). Extract its contents into the website repository root, not into an extra nested folder, then publish using the existing website deployment process.

## Deploy together
1. Publish the website files, including `student-portal/index.html` and `deploy/local-lab-windows-runner/NextGen-LocalLabRunner.ps1`.
2. Deploy `supabase/functions/local-lab-runner/index.ts`.
3. Deploy `supabase/functions/lab-control/index.ts`.
4. Run `supabase/local-lab-lease-pgcrypto-v392.sql` only if the deployed database functions do not already have the `extensions.digest()` correction.
5. Verify the stable runner URL returns HTTP 200 and PowerShell source, not HTML.

## Course resources
- All five supported courses: 6 GB guest RAM, 2 vCPU.
- Course-specific virtual disk sizes remain in the signed backend profile.
- RAM readings are diagnostic; a temporary 6 GB VirtualBox startup test is the VM-engine capability check. No fixed Windows RAM reserve or extra RAM headroom is subtracted.
- Disk and course profile checks run before installing Windows prerequisites/VirtualBox and are repeated before persistent VM provisioning.

## Safety
- Existing device ID is reused on reconnect; no duplicate runner registration is created by changing runner versions.
- Signed manifest verification, student consent, enrollment, authentication, lease ownership and completion health checks remain enabled.
- Existing VMs, disks, SSH keys and artifacts are not deleted or modified.
- The v374 Rocky Linux 10.3 BIOS/MBR + automatic LVM installer configuration is preserved; no installer files were changed.
- Existing Admin Portal metrics/data-loading logic is preserved. Runner telemetry for Local Lab jobs is returned by `lab-control` using the service-role client.
- The optional two-node cluster setup script remains available separately; it is not part of the one-click single-VM setup.

## Validation limits
JSON, URL references, SQL definitions and inline JavaScript syntax are checked during packaging. Windows PowerShell execution, Deno type-checking, Supabase deployment and live VirtualBox provisioning remain target-environment acceptance checks.
