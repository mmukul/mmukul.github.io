# NextGen Local Lab v392.30 — Existing VM Installer Recovery

- Fixes the v392.29 existing-VM fast path that returned `existing_verified` without checking installer media or unattended installation preparation.
- For a powered-off job-owned VM, verifies and reuses the existing VDI and original durable SSH key, downloads/verifies the manifest ISO, regenerates Kickstart from the preserved public key, prepares VirtualBox unattended installation, configures DVD-first boot, verifies the ISO is exposed in VM storage, and starts the same VM in GUI mode.
- If the VM is already running, opens its GUI without powering it off or changing its disks.
- If the VM state is uncertain, the expected VDI is missing, or another disk occupies the expected SATA port, recovery stops safely. It does not delete, unregister, replace, or recreate the VM or VDI.

Validation: ZIP integrity, embedded runner byte equality, embedded SHA-256 equality. Windows PowerShell / VirtualBox runtime validation is required on the target host; this package has not been runtime-tested on Windows in this environment.
