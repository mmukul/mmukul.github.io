# NextGen Local Lab v392.29 — Visible VirtualBox Console Fix

## Fix
- If the job VM is already running, the runner now launches `VirtualBox.exe --startvm <VM name>` to attach/open the visible GUI console.
- If the existing VM is powered off, it starts it using `VBoxManage startvm --type gui`.
- The existing VM, VDI, SSH keys, and device identity are preserved. No headless-to-GUI power cycle, VM deletion, or disk recreation is attempted.
- If the GUI frontend cannot be found or launched, setup reports a specific error instead of claiming the console should already be visible.
- Student Portal embedded runner payload and SHA-256 are synchronized with the standalone runner.

## Validation
Source-level checks: embedded payload byte equality and SHA-256 synchronization; ZIP integrity. Windows/VirtualBox runtime validation must be performed on the target Windows host.
