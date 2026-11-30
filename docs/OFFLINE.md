# LAN and offline operation

Namakdan can serve menus and orders without internet when the browser can still
reach the local Next.js server, Go API, and database over restaurant WiFi.
This is LAN operation, not disconnected-device operation.

## Windows LAN setup (HTTP development mode)

Run the LAN launcher from the repository root. It loads root `.env`, selects a
private LAN IPv4 address (or accepts an explicit `-Ip`), sets the development
URLs below, and opens separate backend and frontend PowerShell windows:

```powershell
.\scripts\lan-start.ps1
.\scripts\lan-start.ps1 -Ip 192.168.1.20
```

The launcher sets `ENV=development`, `PUBLIC_URL=http://<ip>:3000`,
`API_URL=http://<ip>:8080/api/v1`,
`INTERNAL_API_URL=http://127.0.0.1:8080/api/v1`,
`ALLOWED_ORIGINS=http://<ip>:3000`, `COOKIE_DOMAIN=""`, and
`COOKIE_SECURE=auto`. The backend binds to all interfaces on port 8080 by
default; `PORT` changes that port. The frontend binds to `0.0.0.0` on port
3000. Host-only cookies work across these ports.

If Windows blocks access, open an Administrator PowerShell and run
`.\scripts\lan-firewall.ps1`; undo those two Private-profile rules later with
`.\scripts\lan-firewall.ps1 -Remove`. The script is not run automatically.
Keep database port 5432 local; do not expose it to WiFi clients. The phone and
PC must be on the same LAN, and WiFi client isolation must be off.

The launcher queries PostgreSQL for the first active table (demo tables first)
and prints its real `/t/<table-code>` URL. If no active table exists, it says
so rather than inventing a code. `PUBLIC_URL` must already be the PC's LAN IP
before generating table QR codes; otherwise the QR may point to localhost or
an old address.

## Database and demo setup on Windows

The backend reads `DB_HOST`, `DB_PORT`, `DB_USER`, `DB_PASSWORD`, `DB_NAME`,
and `DB_SSLMODE`. Its defaults are `localhost`, `5432`, `namakdan`, empty
password, `namakdan`, and `require`. Root `.env.example` uses
`DB_HOST=postgres` for Docker Compose; for a PostgreSQL service installed on
this same Windows PC, use `DB_HOST=localhost` in the real root `.env`. The
backend gets the password only from `DB_PASSWORD`. This machine's current
`.env` DB connection was checked: PostgreSQL TCP and credentialed query both
succeeded, so PostgreSQL installation steps are not needed.

For a fresh local database, start with `ADMIN_EMAIL` and `ADMIN_PASSWORD` set
in root `.env` (choose a unique password meeting the backend's 12-character
policy), and set:

```dotenv
DEMO_DATA=true
```

On the first backend boot, those admin values create the platform admin and
`DEMO_DATA=true` seeds demo restaurants, menus, and tables. It is idempotent.
The LAN launcher checks for a table after starting the backend. If the demo
already exists and needs reseeding, use the backend PowerShell window launched
by the script: stop the server with Ctrl+C, then run these commands (its
environment was inherited from the launcher):

```powershell
go run .\cmd\app demo seed --owner-email $env:ADMIN_EMAIL
go run .\cmd\app
```

To create an admin explicitly instead of using first-boot `ADMIN_EMAIL` and
`ADMIN_PASSWORD`, run this in the backend window; the command reads the
password from standard input:

```powershell
go run .\cmd\app admin create --email you@example.com --password-stdin
```

If `REGISTRATION_MODE=invite` and another operator needs to sign up, mint an
invite from that same backend window (the code is printed once):

```powershell
go run .\cmd\app invite create --uses 1 --days 7 --name "Phone test"
```

If the launcher cannot find an active demo table, create/activate a table in
the venue dashboard's Tables area and use its generated QR/table code. The app
stores codes in PostgreSQL's `tables.table_code`; do not guess one.

## Phone test checklist

1. Turn the phone and PC VPNs off.
2. Ensure Windows is using the **Private** firewall profile; run
   `.\scripts\lan-firewall.ps1` as Administrator if needed.
3. Turn router WiFi AP/client isolation off.
4. From the repository root, run `.\scripts\lan-start.ps1` and note the phone
   URL and table URL it prints.
5. On the phone, open the printed `http://<LAN-IP>:3000/t/<table-code>` URL,
   load the menu, and submit a cash order.
6. Disconnect only the router's WAN/internet connection (leave WiFi running),
   then repeat opening the table and submitting a cash order.

## Dependency audit and offline behavior

- Fonts/icons — `frontend/src/app/layout.tsx`, `frontend/public/fonts/`,
  `frontend/public/images/` — **needed offline: yes; fixed/already local**:
  DM Sans and DM Serif Display use bundled woff2 files; no Google Fonts import,
  CDN styles/scripts, CAPTCHA, social embed, or map-tile SDK was found.
  **TODO:** Vazirmatn is not present locally. Obtain
  `Vazirmatn[wght].woff2` and put it at
  `frontend/public/fonts/vazirmatn/Vazirmatn[wght].woff2`; add its `@font-face`
  in `frontend/src/app/globals.css`. No download was made.
- API and realtime — `frontend/src/config/publicConfig.ts`,
  `frontend/src/hooks/useSSEEvents.ts`, `backend/cmd/app/main.go` —
  **needed offline: yes; fixed/configurable**: API base, CORS allowlist and
  cookie domain are env-driven; set the LAN values above. SSE is served by the
  local backend and reconnects on interruption; there is no WebSocket
  dependency.
- Telemetry — `frontend/src/lib/sentry/config.ts`,
  `backend/internal/observability/config.go`, `backend/cmd/app/main.go` —
  **needed offline: no; fixed**: Sentry and PostHog are disabled unless their
  `*_ENABLED=true` flag is explicitly set. Frontend PostHog is not initialized.
- Customer image URLs — `frontend/src/config/imageOrigins.json`,
  `frontend/src/components/guest/` — **needed offline: no**: external menu
  image hosts will not load. Use local uploads (`STORAGE_DRIVER=local`) for
  images needed in a LAN-only restaurant; local icons and bundled assets work.
- Exchange rates / Google services — `backend/internal/services/exchange_rate.go`,
  `backend/internal/services/google_places.go`,
  `backend/internal/services/translation.go` — **needed offline: no**:
  Coinbase refresh is bounded and cached rates may remain usable; stale/missing
  rates can prevent conversion/crypto quotes. Google Places lookups and
  Google Translate fail/are unavailable; enter addresses and translations
  manually.
- AI — `backend/internal/llm/`, `backend/internal/server/ai_waiter_handler.go` —
  **needed offline: no**: hosted LLM calls cannot answer. Configure a local
  OpenAI-compatible endpoint such as Ollama on the LAN and pre-load its model,
  or leave AI disabled. AI requests are separate from order submission.
- Auth and messaging — `backend/internal/auth/`, `backend/internal/emails/`,
  `backend/internal/plugins/telegram/` — **needed offline: mixed**: existing
  local email/password accounts work; Google OAuth needs internet, and
  the default `log` email provider does not deliver messages. The existing
  durable email outbox retries failed sends when a real provider/LAN SMTP relay
  is configured. Telegram/WhatsApp notifications need their internet
  services; no active SMS gateway was found. Use existing local accounts and
  configure a LAN SMTP relay for mail.
- Payments — `backend/internal/plugins/{stripe,paypal,mercadopago}/`,
  `backend/internal/blockchain/` — **needed offline: no**: online cards,
  provider redirects/webhooks, and USDC chain verification cannot settle
  without their providers/RPC. Offer cash or manually recorded payment; do not
  mark an unverified online payment as paid.
- PWA/service worker — `frontend/src/providers/PwaInstallProvider.tsx`,
  `frontend/public/sw.js` — **needed offline: partial**: the worker is
  registered when supported and serves a small cached offline HTML page for
  failed navigations; it does not cache the app/API or queue orders. Browsers
  do not allow service workers on plain HTTP LAN IPs (only localhost is a
  secure context), so this URL will not install/work as a PWA. Options are
  HTTPS with a certificate trusted by each device, or a local hostname served
  over trusted HTTPS. Neither is configured here.

Production preflight intentionally permits HTTP only on loopback; a plain-HTTP
LAN install must use development mode as above. Use trusted HTTPS before
exposing the service beyond a private, controlled LAN.
