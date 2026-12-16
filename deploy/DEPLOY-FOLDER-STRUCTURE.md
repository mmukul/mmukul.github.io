# Deployment folder structure

Retain both existing operator folders:
- `deploy/local-lab-windows-runner/`
- `deploy/vps-agent/`

The installer build output is staged in `deploy/downloads/`. The publish step copies the compiled EXE to the website repository root `downloads/` folder because the student portal URL is `/downloads/NextGen-LocalLab-Setup.exe`.

The EXE must be built on Windows with .NET 8, then the root `downloads/` artifact must be committed and deployed. Merely retaining the build output under `deploy/downloads/` does not make it available at the public URL.
