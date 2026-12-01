# NextGen VPS preflight agent (v316)

The agent runs read-only host checks when an administrator requests them from Admin Portal → Infrastructure Preflight. It polls the dedicated `lab-host-agent` Edge Function, claims one queued job, collects checks, and reports the result. A separate, explicitly requested Educates installation job is allowed to change the Kubernetes cluster only after mandatory checks pass. The agent does not expose SSH keys, provider credentials, or Supabase service-role credentials to the browser or VPS agent.

## Supabase setup

1. Apply `supabase/migrations/20261201_infrastructure_preflight_v316.sql`.
2. Deploy both Edge Functions: `lab-control` and `lab-host-agent`.
3. Generate a random secret of at least 32 characters and set it as the `LAB_HOST_AGENT_TOKEN` Edge Function secret. Keep the value private.
4. Set the existing `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` secrets for the Edge Functions as already required by `lab-control`.

## Rocky Linux VPS setup

1. Copy `nextgen-vps-preflight-agent.py` to `/opt/nextgen/nextgen-vps-preflight-agent.py` and set owner root, mode `0750`.
2. Copy `deploy/vps-agent/nextgen-lab-agent.env.example` to `/etc/nextgen-lab-agent.env` and fill in the Supabase project URL, the same agent token, host ID, lab domain, expected public IP, Educates config path and version. The host ID must match the Edge Function `LAB_HOST_ID` and the Admin Portal queue default. Set mode `0600` and owner root.
3. Copy `deploy/vps-agent/nextgen-vps-preflight-agent.service` to `/etc/systemd/system/`.
4. Run `systemctl daemon-reload && systemctl enable --now nextgen-vps-preflight-agent`.
5. Verify with `systemctl status nextgen-vps-preflight-agent` and `journalctl -u nextgen-vps-preflight-agent -n 50 --no-pager`.
6. In Admin Portal, choose **Run automatic VPS checks**. Results appear in Infrastructure Preflight after the agent polls and reports.

The agent requires Python 3, `kubectl`, the Educates CLI, and the existing `/tmp/educates-k3s-traefik.yaml` configuration (or the path set in `NEXTGEN_EDUCATES_CONFIG`). Normal preflight jobs are read-only. Educates installation is a separate, explicit Admin Portal action: the agent reruns mandatory checks and executes `educates admin platform deploy` only if every mandatory check passes. The agent does not install or modify Docker, K3s, Traefik, certificates, or firewall rules.

## Checks reported

- OS family/version, CPU, memory and root disk
- SSH daemon and listening ports
- Docker Engine
- K3s API and node readiness
- Kubernetes StorageClass
- DNS resolution and optional expected public-IP match
- Traefik pods and `traefik` IngressClass
- Traefik ACME resolver and persistent certificate storage
- HTTPS/TLS certificate validity (minimum 7 days remaining) and HTTPS response
- Educates CLI/configuration dry-run, namespace and installed-pod verification
- 15-minute scheduled rechecks and configuration-fingerprint-triggered rechecks

A failed or warning check does not authorize student access. Existing `lab-control` gates continue to require a recent passing provider preflight and host preflight. Re-run checks after host, DNS, ingress or certificate changes.
