# NextGen Local Lab v392.34 — Universal student setup draft

- Student Portal now generates one self-contained `NextGen-LocalLab-Setup.cmd` download.
- Student opens the downloaded CMD file; no PowerShell command copy/paste is required.
- Embedded runner is synchronized byte-for-byte with the standalone runner and SHA-256 verified.
- VirtualBox and Windows OpenSSH Client prerequisites are installed automatically with UAC approval when required.
- SATA detection recognizes IntelAhci and SATA controller names.
- Runtime Windows and live Supabase acceptance tests remain required before production deployment.

See `README-Universal-Student-Installer.md`.


## SATA empty-port detection correction

The runner and Student Portal embedded payload are synchronized. VirtualBox medium values `none`, `<none>`, and empty strings are treated as free ports. Updated runner SHA-256: `6cde239cd8a2cc181ac8d4dc0c26e2d3b60b5d13d6a14ee8f7f880d6e1cdf9b3`.
