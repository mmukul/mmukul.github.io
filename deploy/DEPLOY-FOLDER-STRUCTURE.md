# Deployment folder retention correction

The existing `deploy/local-lab-windows-runner/` and `deploy/vps-agent/` folders are retained.
The Windows runner copy is synchronized from the canonical embedded runner resource. Old version-specific README files were consolidated into one folder README to keep deployment simple.

Student distribution remains a single `NextGen-LocalLab-Setup.exe`; operator deployment files are not separate student downloads.
