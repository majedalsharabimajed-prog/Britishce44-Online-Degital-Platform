#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════
# Britishce44 — Contabo VPS Deployment Script
# Target: Contabo VPS (Ubuntu 22.04+)
# ═══════════════════════════════════════════════════════════
set -euo pipefail

# ─── CONFIGURE THESE ─────────────────────────────────────
DOMAIN="YOUR_DOMAIN_OR_VPS_IP"
#                   ↑ Set to your domain (e.g., api.britishce44.com)
#                     or your Contabo VPS IP address
FRONTEND_DOMAIN="platform.yourdomain.com"
#                   ↑ Your Hostinger subdomain where the SPA is hosted
ROOT_DIR="/opt/britishce44"
API_PORT=5000
# ═══════════════════════════════════════════════════════════

# Auto-generate credentials
POSTGRES_PASSWORD="b44_$(openssl rand -hex 12)"
TURN_SECRET="turn_$(openssl rand -hex 8)"
VPS_IP=$(curl -4 -s ifconfig.me 2>/dev/null || echo "YOUR_VPS_IP")

echo ""
echo "╔════════════════════════════════════════════════════╗"
echo "║   Britishce44 — Contabo VPS DEPLOY                ║"
echo "║   Frontend (Hostinger): $FRONTEND_DOMAIN"
echo "║   Backend (Contabo):    $DOMAIN ($VPS_IP)"
echo "╚════════════════════════════════════════════════════╝"
echo ""

# ─── Step 1: System ─────────────────────────────────────
echo "[1/8] Installing system dependencies..."
apt update -qq && apt upgrade -y -qq
apt install -y -qq curl gnupg git nginx ufw \
  docker.io docker-compose-v2 certbot python3-certbot-nginx
echo "  OK  system packages installed"

# ─── Step 2: Node.js + pnpm ─────────────────────────────
echo "[2/8] Installing Node.js + pnpm..."
curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
apt install -y -qq nodejs
npm install -g pnpm pm2
echo "  OK  Node.js $(node -V) + pnpm $(pnpm -V)"

# ─── Step 3: Project ────────────────────────────────────
echo "[3/8] Setting up project directory..."
mkdir -p "$ROOT_DIR"

if [ -d "$ROOT_DIR/.git" ]; then
  echo "  → Pulling latest..."
  cd "$ROOT_DIR" && git pull
else
  echo "  ⚠  No git repo found at $ROOT_DIR"
  echo "     Get the project files first via:"
  echo "       git clone <YOUR_REPO_URL> $ROOT_DIR"
  echo "     OR scp from local machine, then re-run."
  exit 1
fi

cd "$ROOT_DIR"
pnpm install --frozen-lockfile 2>/dev/null || pnpm install
echo "  OK  dependencies installed"

# ─── Step 4: Environment ────────────────────────────────
echo "[4/8] Configuring environment..."

# Backend .env — points to local PostgreSQL + Coturn on Contabo
cat > artifacts/api-server/.env << ENV
DATABASE_URL=postgres://britishce44:${POSTGRES_PASSWORD}@localhost:5432/britishce44
PORT=${API_PORT}
MEDIASOUP_ANNOUNCED_IP=${VPS_IP}
# CORS: allow the Hostinger frontend domain
CORS_ORIGIN=https://${FRONTEND_DOMAIN}
# Google OAuth (uncomment and fill in):
# GOOGLE_CLIENT_ID=xxx.apps.googleusercontent.com
# GOOGLE_CLIENT_SECRET=xxx
# GOOGLE_REFRESH_TOKEN=xxx
# OpenAI (uncomment and fill in):
# OPENAI_API_KEY=sk-...
ENV

# Frontend .env — points to the Contabo VPS for API calls
cat > artifacts/britishce44/.env << ENV
VITE_ONLINE_MODE=true
VITE_SIGNALING_URL=https://${DOMAIN}
VITE_TURN_SERVERS=[{"urls":"turn:${DOMAIN}:3478","username":"britishce44","credential":"${TURN_SECRET}"}]
BASE_PATH=/
PORT=8080
ENV

echo "  OK  .env files written"
echo "  ⚠  SAVE THESE CREDENTIALS:"
echo "     PostgreSQL: britishce44 / $POSTGRES_PASSWORD"
echo "     TURN:       britishce44 / $TURN_SECRET"

# ─── Step 5: Docker (PostgreSQL + Coturn) ──────────────
echo "[5/8] Starting PostgreSQL & TURN server..."

cat > docker-compose.yml << 'DOCKER'
version: "3.9"

services:
  postgres:
    image: postgres:16-alpine
    container_name: britishce44-db
    restart: unless-stopped
    network_mode: host
    environment:
      POSTGRES_USER: britishce44
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD}
      POSTGRES_DB: britishce44
    volumes:
      - pgdata:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U britishce44"]
      interval: 5s
      timeout: 5s
      retries: 5

  coturn:
    image: coturn/coturn:latest
    container_name: britishce44-turn
    restart: unless-stopped
    network_mode: host
    command: >
      -n --log-file=stdout --realm=britishce44.com
      --listening-port=3478 --tls-listening-port=5349
      --fingerprint --lt-cred-mech
      --user=britishce44:${TURN_SECRET}
      --total-quota=100 --stale-nonce=600
      --no-multicast-peers --no-cli

volumes:
  pgdata:
DOCKER

export POSTGRES_PASSWORD TURN_SECRET
docker compose up -d

echo "  ⏳ Waiting for PostgreSQL..."
for i in $(seq 1 30); do
  if docker exec britishce44-db pg_isready -U britishce44 &>/dev/null; then
    echo "  OK  PostgreSQL ready (${i}s)"
    break
  fi
  sleep 1
done

# ─── Step 6: Database Schema ────────────────────────────
echo "[6/8] Pushing database schema..."
pnpm --filter @workspace/db run push
echo "  OK  database schema pushed"

# ─── Step 7: Build & Start API ──────────────────────────
echo "[7/8] Building & starting API server..."
pnpm --filter @workspace/api-server run build
echo "  OK  api-server built"

pm2 delete britishce44-api 2>/dev/null || true
pm2 start node --name "britishce44-api" \
  -- --enable-source-maps artifacts/api-server/dist/index.mjs
pm2 save
pm2 startup systemd -u root --hp /root 2>/dev/null || true
echo "  OK  api-server started via PM2 (port ${API_PORT})"

# ─── Step 8: Nginx Reverse Proxy ────────────────────────
echo "[8/8] Configuring Nginx reverse proxy..."

# Create necessary directories
mkdir -p /etc/nginx/ssl

cat > /etc/nginx/sites-available/britishce44-api << 'NGINX'
server {
    listen 80;
    server_name _;

    # Redirect to HTTPS (once cert is set up)
    # return 301 https://$host$request_uri;

    # ─── API proxy ────────────────────────────────
    location /api/ {
        proxy_pass http://127.0.0.1:5000;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_cache_bypass $http_upgrade;

        # Rate limiting
        limit_req zone=api burst=30 nodelay;
        limit_req_status 429;
    }

    # ─── Socket.IO (WebSocket upgrade) ────────────
    location /api/socket.io/ {
        proxy_pass http://127.0.0.1:5000;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host $host;
        proxy_read_timeout 86400;
    }

    # ─── Health check ─────────────────────────────
    location /api/healthz {
        proxy_pass http://127.0.0.1:5000/api/healthz;
        access_log off;
        return 200 "ok";
    }

    # ─── Deny all other requests ──────────────────
    location / {
        return 404;
    }
}

# Rate limiting zone (shared memory)
limit_req_zone $binary_remote_addr zone=api:10m rate=10r/s;
NGINX

ln -sf /etc/nginx/sites-available/britishce44-api /etc/nginx/sites-enabled/
rm -f /etc/nginx/sites-enabled/default
nginx -t && systemctl reload nginx
echo "  OK  nginx configured as API reverse proxy"

# ─── Firewall (Contabo-optimized) ──────────────────────
echo "  → Configuring UFW firewall..."
ufw --force reset
ufw default deny incoming
ufw default allow outgoing
ufw allow 22/tcp              # SSH
ufw allow 80/tcp              # HTTP (for certbot)
ufw allow 443/tcp             # HTTPS
ufw allow 3478/udp            # TURN (STUN)
ufw allow 3478/tcp            # TURN (TCP fallback)
ufw allow 5349/udp            # TURN (TLS)
ufw allow 5349/tcp            # TURN (TLS)
ufw allow 49152:65535/udp     # Mediasoup dynamic ports
ufw --force enable
echo "  OK  firewall configured (SSH, HTTP, HTTPS, TURN, Mediasoup)"

# ─── Done ──────────────────────────────────────────────
echo ""
echo "╔════════════════════════════════════════════════════╗"
echo "║   ✅ CONTABO DEPLOYMENT COMPLETE                   ║"
echo "╠════════════════════════════════════════════════════╣"
echo "║                                                    "
echo "║   API:         https://${DOMAIN}/api/healthz       "
echo "║   Frontend:    https://${FRONTEND_DOMAIN}          "
echo "║                                                    "
echo "║   IMPORTANT:                                       "
echo "║                                                    "
echo "║   1. Build the frontend LOCALLY and upload to      "
echo "║      your Hostinger subdomain:                     "
echo "║                                                    "
echo "║      cd artifacts/britishce44                      "
echo "║      VITE_SIGNALING_URL=https://${DOMAIN} \\       "
echo "║      VITE_ONLINE_MODE=true \\                      "
echo "║      pnpm run build                                "
echo "║      # Upload dist/public/ to Hostinger            "
echo "║                                                    "
echo "║   2. Get SSL certificate:                          "
echo "║      certbot --nginx -d ${DOMAIN}                  "
echo "║                                                    "
echo "║   3. Update the CORS_ORIGIN in .env if needed      "
echo "║      and restart the API:                          "
echo "║      pm2 restart britishce44-api                   "
echo "║                                                    "
echo "║   Manage:                                          "
echo "║      pm2 status | pm2 logs britishce44-api         "
echo "║      docker compose logs -f                        "
echo "║                                                    "
echo "╚════════════════════════════════════════════════════╝"
echo ""
echo "  Credentials (save these!):"
echo "  ─────────────────────────────────"
echo "  DB:        britishce44 / $POSTGRES_PASSWORD"
echo "  TURN:      britishce44 / $TURN_SECRET"
echo "  VPS IP:    $VPS_IP"
