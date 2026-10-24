#!/bin/sh
set -e

APP_HOST="${APP_HOST:-cartyshop.store}"
CERT_NAME="${CERT_NAME:-$APP_HOST}"
ENABLE_WWW_ALIAS="${ENABLE_WWW_ALIAS:-$([ "$APP_HOST" = "cartyshop.store" ] && echo "true" || echo "false")}"

CERT_DIR="/etc/letsencrypt/live/$CERT_NAME"
FULLCHAIN="$CERT_DIR/fullchain.pem"
PRIVKEY="$CERT_DIR/privkey.pem"

# Fail-closed certificate check: exact match only, no fallback to arbitrary directories
if [ -f "$FULLCHAIN" ] && [ -f "$PRIVKEY" ]; then
    echo "[ssl-bootstrap] Found expected TLS certificate for '$CERT_NAME' at $FULLCHAIN"

    SERVER_NAMES="$APP_HOST"
    if [ "$ENABLE_WWW_ALIAS" = "true" ] || [ "$ENABLE_WWW_ALIAS" = "1" ]; then
        if openssl x509 -in "$FULLCHAIN" -text -noout 2>/dev/null | grep -q "DNS:www\.$APP_HOST"; then
            SERVER_NAMES="$SERVER_NAMES www.$APP_HOST"
        else
            echo "[ssl-bootstrap] Notice: www.$APP_HOST not in certificate SANs; omitting www alias."
        fi
    fi
    SERVER_NAMES="$SERVER_NAMES localhost"

    echo "[ssl-bootstrap] Activating production HTTPS Nginx configuration for: $SERVER_NAMES"
    if [ -f /etc/nginx/nginx.server.conf ]; then
        sed -e "s|\${SERVER_NAMES}|$SERVER_NAMES|g" \
            -e "s|\${SSL_CERTIFICATE}|$FULLCHAIN|g" \
            -e "s|\${SSL_CERTIFICATE_KEY}|$PRIVKEY|g" \
            -e "s|/etc/letsencrypt/live/cartyshop.store/fullchain.pem|$FULLCHAIN|g" \
            -e "s|/etc/letsencrypt/live/cartyshop.store/privkey.pem|$PRIVKEY|g" \
            /etc/nginx/nginx.server.conf > /etc/nginx/conf.d/default.conf
    fi
else
    echo "[ssl-bootstrap] Expected TLS certificate for '$CERT_NAME' not found at $FULLCHAIN."
    echo "[ssl-bootstrap] Remaining in ACME HTTP-01 bootstrap mode on port 80."
    cat << 'BOOTSTRAP_CONF' > /etc/nginx/conf.d/default.conf
server {
    listen 80 default_server;
    server_name _;

    location /.well-known/acme-challenge/ {
        root /var/www/certbot;
    }

    location / {
        default_type text/plain;
        return 503 "TLS certificate not yet configured. ACME HTTP-01 challenge listener is active.\n";
    }
}
BOOTSTRAP_CONF
fi
