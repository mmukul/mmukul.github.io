# NextGen VPS preflight agent v353

## Deployment

1. Apply `supabase/migrations/20261202_infrastructure_preflight_v318.sql` in the target Supabase project.
2. Deploy the `lab-control` and `lab-host-agent` Edge Functions.
3. Set the Edge Function secret `LAB_HOST_AGENT_TOKEN` to a random secret of at least 32 characters.
4. Copy `nextgen-vps-preflight-agent.env.example` to `/etc/nextgen-vps-agent.env`; configure the Supabase project URL, the same token, a stable agent ID, and the exact target public IPv4. Set file permissions to `0600`.
5. Install `/opt/nextgen/nextgen-vps-preflight-agent-v353.py` and the supplied systemd service file.
6. Run `systemctl daemon-reload && systemctl enable --now nextgen-vps-preflight-agent`.
7. Confirm the Admin Portal reports `Agent CONNECTED` and the expected target IP before requesting host checks.

The agent only polls jobs matching its configured public IP. Reports are rejected unless the job target, agent public IP, and report public IP match. Agent online status is based on a heartbeat/poll within 90 seconds. Unfinished jobs expire after 10 minutes; failed/expired jobs may be retried up to three times.

## Free-credit-only provisioning gate

Configure exactly one E2E free-credit Edge Function secret:

- `E2E_FREE_CREDIT_BALANCE_INR` — operator-maintained available-credit estimate in INR.

No other `E2E_FREE_CREDIT_*` secrets are required. The gate is always enabled: if the balance is missing, invalid, zero, or insufficient for the estimated duration, VPS creation is blocked. Paid fallback is not permitted.

**Important limitation:** this value is a manually maintained snapshot. This package does not implement a live E2E credit-balance API lookup, credit reservation, or balance decrement. Concurrent requests can each pass against the same configured snapshot. The gate is estimate-based and does not guarantee that E2E will apply credits to a particular VPS. Update the value manually after checking the provider account and account for other usage before provisioning.


## Website v318 preflight compatibility

Use the included `nextgen-vps-preflight-agent-v353.py` with the matching systemd unit.
The v353 agent sends `agent_id`, `public_ip`, `hostname`, and `agent_version` on both
poll and report requests; the authenticated `lab-host-agent` function requires these
identity fields. The older v352 script does not send the complete identity payload and
is not compatible with the current function contract.

Before deploying either Edge Function, apply:
`supabase/migrations/20261202_infrastructure_preflight_v318.sql`

Set `NEXTGEN_AGENT_PUBLIC_IP` to the VPS public IPv4 address in the root-only
`/etc/nextgen-vps-agent.env` file. Keep `NEXTGEN_AGENT_TOKEN` identical to the
`LAB_HOST_AGENT_TOKEN` Supabase Edge Function secret. The agent performs read-only
checks; it does not install or modify Docker, K3s, firewall, DNS, or other services.
