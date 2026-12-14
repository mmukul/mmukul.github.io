# NextGen Universal Student Installer — v392.34 draft

## Student workflow

1. Student signs in and opens the approved Local Lab assignment.
2. Student clicks **Download Setup** once.
3. Student opens Downloads and double-clicks `NextGen-LocalLab-Setup.cmd`.
4. The setup extracts the embedded runner to the user's LocalAppData folder, verifies its SHA-256, and starts the runner with the one-time enrollment handoff.
5. The runner automatically checks the signed job manifest, host resources, and VirtualBox capability.
6. If VirtualBox is missing, the runner downloads the official Oracle installer, validates its Authenticode signature, and requests Windows UAC approval.
7. If Windows OpenSSH Client is missing, the runner installs the built-in Windows capability through an elevated PowerShell process and verifies `ssh-keygen.exe`.
8. The runner provisions the assigned VM and reports progress to the Student Portal.

## Changes in this source package

- Student Portal embeds the exact standalone runner bytes and matching SHA-256: `0f29740915edd2d1c587471f50c661df4a01798d5a80aa162c280755a6c7d1d6`.
- The download is a single `.cmd` launcher containing the generated handoff script and embedded runner. Students no longer need to copy/paste a PowerShell command.
- VirtualBox installation no longer asks for an interactive Y/N response; official download and signature validation are automatic, with Windows UAC consent when required.
- Windows OpenSSH Client installation is automated with UAC approval when missing.
- SATA controller detection recognizes both `IntelAhci` and SATA controller names.
- Existing VM, disk, SSH key and job-identity preservation logic is retained.

## Important platform limitation

A local VM still requires compatible CPU virtualization, a supported Windows host, sufficient memory and disk, and a working hypervisor. The installer automates dependency setup but cannot remove these hardware/OS requirements. If local virtualization is unsupported, route the student to Browser-Based Cloud Lab rather than asking them to change security settings.

## Release status and validation boundary

This is a source-package implementation draft. The Windows `.cmd` is generated dynamically by the Student Portal; this repository does not contain a compiled or Authenticode-signed `.exe`. Before production release, validate the generated launcher on clean Windows 10/11 x64 machines, with and without VirtualBox/OpenSSH, including UAC cancellation, reboot-required installation, Hyper-V/VBS conflicts, interrupted downloads, existing VM recovery, and live Supabase job/lease reporting.

The uploaded repository's course resource profiles and signed backend course sizing were not changed. The v374 Rocky Linux BIOS/MBR and automatic LVM guest-installation behavior was not intentionally changed.
