# NextGen VPS preflight agent v353

1. Apply `supabase/migrations/20261201_v353_agent_identity_and_temporary_credit_mode.sql`.
2. Deploy `lab-control` and `lab-host-agent` Edge Functions.
3. Set Edge Function secret `LAB_HOST_AGENT_TOKEN` to a random secret of at least 32 characters.
4. Copy the env example to `/etc/nextgen-vps-agent.env`, fill in the Supabase project URL, same token, stable agent ID and exact target public IPv4. Set permissions to `0600`.
5. Install the v353 Python agent at `/opt/nextgen/nextgen-vps-preflight-agent-v353.py`; install the service file in `/etc/systemd/system/`.
6. Run `systemctl daemon-reload && systemctl enable --now nextgen-vps-preflight-agent`.
7. Confirm Admin Portal shows `Agent CONNECTED` and the target IP before requesting checks.

The agent only polls for jobs matching its configured public IP. Reports are rejected if the job target, agent public IP and report public IP do not match. Agent online status is based on a heartbeat/poll within 90 seconds. Unfinished jobs expire after 10 minutes and failed/expired jobs may be retried up to three times from the Admin Portal.

## Temporary free-credit-only mode

The `lab-control` provisioning path defaults to free-credit-only mode. To authorize a temporary provisioning attempt, verify the remaining eligible credit balance and automatic credit application in the E2E console, then set these Supabase Edge Function secrets:

- `E2E_FREE_CREDIT_ONLY=true`
- `E2E_FREE_CREDIT_BALANCE_INR` — verified balance, not a browser-entered estimate
- `E2E_FREE_CREDIT_VERIFIED_AT` — ISO timestamp, no older than 24 hours
- `E2E_FREE_CREDIT_VALID_UNTIL` — ISO expiry timestamp
- `E2E_FREE_CREDIT_ONLY_CONFIRMATION=E2E_FREE_CREDIT_ONLY_CONFIRMED` — only after confirming E2E applies account credits to node charges automatically

If any value is missing, expired, unsupported, or insufficient for the requested duration, VPS creation is blocked. No paid fallback or manual-rate override is permitted. This is a temporary safety policy; remove/disable it only through a separately reviewed release and explicit approval.
