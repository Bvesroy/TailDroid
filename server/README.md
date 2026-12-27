# TailDroid Anywhere — Self-Hosted Signalling & TURN Stack

This directory contains the self-hostable **TailDroid Anywhere** rendezvous stack:

- **`signalling/`** — Lightweight Node.js 20 WebSocket signalling server (`ws`) with HMAC-SHA256 device registration (`mac` & `android` roles), peer presence lookup, WebRTC `offer` / `answer` / `ice-candidate` / `hangup` forwarding, optional time-limited TURN credential minting, and `/health` HTTP endpoint.
- **`coturn/`** — Production-ready `coturn` STUN/TURN configuration (`turnserver.conf`) for NAT traversal when direct P2P / Tailscale is unavailable.
- **`docker-compose.yml`** — Orchestrates both `signalling` and `coturn` containers.

---

## 1. Prerequisites

- A Linux VPS with a public IPv4 (and optionally IPv6) address
- Docker Engine + Docker Compose v2 (`docker compose`)
- Two DNS `A` records pointing to your VPS IP (recommended):
  - `signal.example.com` (for `wss://` signalling)
  - `turn.example.com` (for `stun:` / `turn:` / `turns:`)

---

## 2. Firewall Configuration

Open the following ports on your VPS firewall (`ufw` / cloud security group):

| Port | Protocol | Purpose |
| :--- | :--- | :--- |
| `443` | TCP | HTTPS / `wss://` TLS termination (Caddy or Nginx) |
| `8443` | TCP | Optional direct signalling port (if not proxying via `443`) |
| `3478` | UDP & TCP | STUN / TURN |
| `5349` | TCP | TURNS (TURN over TLS) |
| `49152-65535` | UDP | `coturn` media relay port range |

Example with `ufw`:

```bash
sudo ufw allow 443/tcp
sudo ufw allow 8443/tcp
sudo ufw allow 3478/tcp
sudo ufw allow 3478/udp
sudo ufw allow 5349/tcp
sudo ufw allow 49152:65535/udp
```

---

## 3. Configure Secrets & `coturn`

1. Copy `.env.example` to `.env` and generate strong secrets:

   ```bash
   cd server
   cp .env.example .env
   openssl rand -hex 32   # use for SIGNALLING_SECRET
   openssl rand -hex 32   # use for TURN_SECRET
   ```

2. Update `coturn/turnserver.conf`:
   - Set `static-auth-secret` to the **same** value as `TURN_SECRET` in `.env`.
   - Set `realm=turn.example.com` to your TURN domain.
   - If your VPS is behind 1:1 NAT (AWS EC2, GCP, Oracle Cloud), uncomment and set `external-ip=PUBLIC_IP/PRIVATE_IP`.
   - Once TLS certificates are issued (e.g. via Certbot/Caddy), mount the cert directory in `docker-compose.yml` and uncomment `cert=` and `pkey=` in `coturn/turnserver.conf` to enable `5349/tcp` (`turns:`).

---

## 4. Start the Stack

```bash
docker compose up -d --build
```

Verify both services are running and check `/health`:

```bash
docker compose ps
curl -s http://127.0.0.1:8443/health
```

Expected response:

```json
{"status":"ok","uptimeSec":12,"clients":{"total":0,"mac":0,"android":0},"pairs":0}
```

---

## 5. TLS Termination (`wss://`) with Caddy or Nginx

TailDroid clients should connect over **`wss://`** in production. Place Caddy or Nginx in front of the `signalling` container (`127.0.0.1:8443`).

### Option A: Caddy (Automatic Let's Encrypt)

```caddyfile
signal.example.com {
    reverse_proxy 127.0.0.1:8443
}
```

### Option B: Nginx

```nginx
server {
    listen 443 ssl http2;
    server_name signal.example.com;

    ssl_certificate     /etc/letsencrypt/live/signal.example.com/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/signal.example.com/privkey.pem;

    location / {
        proxy_pass http://127.0.0.1:8443;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_read_timeout 3600s;
    }
}
```

---

## 6. Configure TailDroid (Mac & Android)

Enter your self-hosted endpoints and shared secret in TailDroid's **Anywhere** settings on both your Mac and Android companion:

- **Signalling URL**: `wss://signal.example.com` (or `wss://signal.example.com:8443`)
- **TURN / STUN URLs**:
  - `stun:turn.example.com:3478`
  - `turn:turn.example.com:3478?transport=udp`
  - `turns:turn.example.com:5349?transport=tcp`
- **Signalling HMAC Secret**: the `SIGNALLING_SECRET` from `.env`
- **Pair ID**: matching pair identifier configured on both devices

---

## 7. Signalling Protocol Reference

1. **Register** (first WebSocket message within `10s`):
   - Canonical HMAC-SHA256 input: `"<deviceId>:<role>:<pairId>:<timestamp>"` (where `role` is `"mac"` or `"android"`, `timestamp` is Unix epoch seconds, and `signature` is lowercase/uppercase hex).
   ```json
   {
     "type": "register",
     "deviceId": "mac-studio-01",
     "role": "mac",
     "pairId": "pair-123",
     "timestamp": 1735293237,
     "signature": "<64-char-hex-hmac-sha256>"
   }
   ```
2. **Presence Lookup**:
   ```json
   { "type": "presence" }
   ```
3. **WebRTC Relay** (`offer`, `answer`, `ice-candidate`, `hangup`):
   ```json
   {
     "type": "offer",
     "to": "pixel-9",
     "sdp": "..."
   }
   ```
   The server verifies `to` belongs to the same `pairId`, stamps `from`, `fromRole`, and `pairId`, and forwards the message to the target peer.
