# Deployment folder structure

```text
downloads/
└── NextGen-LocalLab-Setup.ps1       # single student download served by website
deploy/
├── downloads/
│   ├── NextGen-LocalLab-Setup.ps1   # staged copy
│   └── README.txt
├── local-lab-windows-runner/        # existing runner, profiles, docs and cluster setup
├── vps-agent/                      # existing VPS agent deployment assets
├── database/                        # existing migrations
├── Build-LocalLab-Installer.ps1     # deprecated; no longer required
└── Publish-LocalLab-Installer.ps1   # deprecated; no longer required
```

The student downloads one PS1 file. No EXE compilation or installer workflow is required.
