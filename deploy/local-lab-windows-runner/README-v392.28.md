# NextGen Local Lab v392.28 — Enrollment handoff hardening

- Extends the one-time enrollment code lifetime from 15 to 60 minutes to accommodate download and launch time.
- Codes remain single-use, student/job-bound, and are invalidated when a newer code is issued by the existing database RPC.
- Updates runner version to v392.28 and improves the recovery instruction on HTTP redemption failures.
- Preserves device identity, existing credential files, VMs, disks, SSH keys, and artifacts.
- Synchronizes the embedded Student Portal runner payload with the standalone PowerShell runner.

SHA-256: `669ff41ed2e28a60cd1c537d4b71aca9183263d4e0aa583ee6db379a13465b09`

Validation: source payload synchronization and ZIP integrity checks. Windows PowerShell, live Supabase RPC, and VirtualBox runtime validation were not available in this environment. This release reduces expiry-related failures; it does not prove the live database RPC contract is correctly deployed.
