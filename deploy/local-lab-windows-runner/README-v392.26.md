# NextGen Local Lab v392.26 — Visible VM and registration verification

- Uses the v392.25 source as its baseline, preserving the signed manifest flow, per-job Ed25519 SSH key, v374-compatible BIOS/MBR + automatic LVM Kickstart, VirtualBox unattended password workaround, disk handling and lease renewal.
- Starts new persistent course VMs with the VirtualBox GUI frontend (`--type gui`) so the installer is visible to the student instead of running headless. A powered-off exact-job VM resumed by the runner is also started in GUI mode.
- Verifies immediately after `createvm --register` that the same VBoxManage profile lists the VM and that `showvminfo` returns its UUID. Verifies registration and VM state again after startup.
- Captures a guest-console screenshot and machine-readable VM configuration every five minutes while SSH readiness is pending (diagnostic artifacts are stored beside the VM disk).
- Preserves existing VMs/disks/keys/ISO and never unregisters or deletes ambiguous artifacts. Does not reset device identity or registration.
- Student Portal embedded runner payload and SHA-256 are synchronized exactly with the standalone runner.

Runner SHA-256: `47d72cde32a001f84aa8631bc64fca977da56a081ac95fd9f16630c0e83680cf`

Validation: embedded payload byte equality, SHA-256 equality, required source markers and ZIP integrity. This environment cannot execute Windows PowerShell or VirtualBox, so guest installation completion is not runtime-certified.
