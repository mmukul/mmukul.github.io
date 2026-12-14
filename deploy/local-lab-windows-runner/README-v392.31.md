# NextGen Local Lab v392.31 — Installer Boot Verification Fix

- Reasserts BIOS firmware, VMSVGA graphics with 3D acceleration disabled, and DVD-first boot **after** VirtualBox unattended preparation, not only before it.
- Verifies that the expected Rocky Linux ISO is attached to an optical storage slot. If it is missing, the runner attaches it only when IDE port 0 is empty; it never replaces another medium.
- Verifies `boot1=dvd` before starting the VM and records the observed optical media lines.
- Applies the same verification to fresh and powered-off existing-VM recovery paths.
- Normalizes VirtualBox machine-readable VDI paths before comparing them, avoiding false mismatches caused by escaped Windows path separators.
- Captures the VirtualBox log tail alongside the screenshot and VM configuration snapshot when guest SSH is still unavailable after five minutes.
- Updates the Student Portal embedded runner and SHA-256 integrity value to match the standalone runner byte-for-byte.

Safety: Existing VM registration, VDI, SSH key files, and other artifacts are not deleted or recreated. If IDE port 0 contains a different medium, recovery stops without replacing it.

Validation performed: ZIP integrity, PowerShell source structural checks, embedded payload byte equality, embedded SHA-256 equality, and changed-file audit. This environment cannot execute Windows PowerShell or VirtualBox; a target-host runtime test is still required.
