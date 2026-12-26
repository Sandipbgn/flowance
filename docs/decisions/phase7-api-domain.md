# Phase 7: public API domain

`https://flowanceeapi.syntaxkitchen.com` -> shared host Caddy (`proxy-caddy`) -> `flowance-server:3000`.

## Decision
- The host already runs one shared Caddy container (config in `/opt/proxy`, one file per site in `sites/`), behind Cloudflare with `auto_https off`. Flowance gets `sites/flowance.caddy`, same pattern as `fuchche-run`: self-signed origin certificate (Cloudflare SSL mode "Full").
- `flowance-server` joins the external Docker network `web` (compose `networks: [default, web]`) so Caddy reaches it by name. The `127.0.0.1:3200` port stays for SSH/tunnel use. The DB stays on the private default network only.
- Client IP: Cloudflare sets `CF-Connecting-IP`; Caddy passes it as `X-Forwarded-For`; the API runs with `TRUST_PROXY_HOPS=1`. Without this every user would share Cloudflare's edge IP in the rate limits.

## Alternatives
- nginx on the host: nothing listens there, ports 80/443 belong to the shared Caddy. Rejected.
- Own Caddy/ACME for Flowance: Cloudflare in front makes ACME fail, and the ports are taken. Rejected.
- Cloudflare Origin CA certificate (Full strict): better, needs a certificate created in the Cloudflare dashboard. Upgrade path: replace `certs/flowance.pem/.key`, set SSL mode to Full (strict).
- Caddy `trusted_proxies` with Cloudflare ranges: correct but needs a maintained IP list. `header_up` from `CF-Connecting-IP` is simpler.

## Limits
- Someone who reaches the origin IP directly (bypassing Cloudflare) can fake `CF-Connecting-IP`. Firewall 80/443 to Cloudflare ranges to close it.
- The app's default `API_BASE_URL` is now this domain; debug builds still override it with `--dart-define`.
