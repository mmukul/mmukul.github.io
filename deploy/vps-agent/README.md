# NextGen VPS preflight agent v352

The agent is a one-time service installed on the existing VPS. It polls the Supabase `lab-host-agent` Edge Function over HTTPS, claims queued read-only checks, executes local inspection commands, and submits results. It does not install packages, change firewall rules, restart services, provision nodes, or install Educates.

## Supabase setup
1. Apply `supabase/migrations/20261201_automatic_host_preflight_agent_v352.sql`.
2. Deploy `lab-control` and `lab-host-agent`.
3. Set the same high-entropy `LAB_HOST_AGENT_TOKEN` secret for the `lab-host-agent` Edge Function and VPS environment file. Keep it server-side only.

## Install once on the existing Rocky Linux VPS
1. Copy `nextgen-vps-preflight-agent-v352.py` to `/opt/nextgen/` and make it root-owned/readable.
2. Copy `nextgen-vps-preflight-agent.env.example` to `/etc/nextgen-vps-preflight-agent.env`; set the project URL and matching token.
3. Copy the systemd unit to `/etc/systemd/system/nextgen-vps-preflight-agent.service`.
4. Run `chmod 600 /etc/nextgen-vps-preflight-agent.env && systemctl daemon-reload && systemctl enable --now nextgen-vps-preflight-agent`.
5. Verify with `systemctl status nextgen-vps-preflight-agent` and `journalctl -u nextgen-vps-preflight-agent -f`.

The Admin Portal's **Run automatic VPS checks** button queues a job. No JSON upload is needed. The agent must be installed and running once for automatic checks to execute. Checks are read-only; HTTPS verification requires public DNS to resolve to the configured public IP.
