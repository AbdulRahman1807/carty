#!/bin/sh
set -e

: "${APP_HOST:?APP_HOST must be set to the domain of this store}"
CERT_NAME="${CERT_NAME:-$APP_HOST}"
ENABLE_WWW_ALIAS="${ENABLE_WWW_ALIAS:-false}"

TLS_MODE="${TLS_MODE:-direct}"
CERT_DIR="/etc/letsencrypt/live/$CERT_NAME"
FULLCHAIN="$CERT_DIR/fullchain.pem"
PRIVKEY="$CERT_DIR/privkey.pem"

case "$TLS_MODE" in
    direct|proxy) ;;
    *)
        echo "[ssl-bootstrap] TLS_MODE must be 'direct' or 'proxy', not '$TLS_MODE'." >&2
        exit 1
        ;;
esac

want_www() {
    [ "$ENABLE_WWW_ALIAS" = "true" ] || [ "$ENABLE_WWW_ALIAS" = "1" ]
}

# Renders nginx.server.conf as default.conf. $1: the server names; the rest are sed expressions.
render() {
    names="$1"
    shift
    if [ ! -f /etc/nginx/nginx.server.conf ]; then
        echo "[ssl-bootstrap] /etc/nginx/nginx.server.conf is not mounted; refusing to start without the store's configuration." >&2
        exit 1
    fi
    sed "$@" \
        -e "s|\${SERVER_NAMES}|$names|g" \
        -e "s|\${APP_HOST}|$APP_HOST|g" \
        /etc/nginx/nginx.server.conf > /etc/nginx/conf.d/default.conf
}

if [ "$TLS_MODE" = "proxy" ]; then
    SERVER_NAMES="$APP_HOST"
    if want_www; then SERVER_NAMES="$SERVER_NAMES www.$APP_HOST"; fi

    REAL_IP_SOURCES=""
    for cidr in ${TRUSTED_PROXY_CIDRS:-10.0.0.0/8 172.16.0.0/12 192.168.0.0/16}; do
        REAL_IP_SOURCES="$REAL_IP_SOURCES set_real_ip_from $cidr;"
    done

    echo "[ssl-bootstrap] TLS is terminated in front of nginx: serving HTTP on port 80 for: $SERVER_NAMES"
    render "$SERVER_NAMES localhost" \
        -e '/^#tls-begin$/,/^#tls-end$/d' \
        -e 's|#proxy-only ||' \
        -e "s|\${REAL_IP_SOURCES}|$REAL_IP_SOURCES|g" \
        -e "s|\${REAL_IP_HEADER}|${REAL_IP_HEADER:-X-Forwarded-For}|g" \
        -e 's|X-Forwarded-Proto \$scheme;|X-Forwarded-Proto https;|g'
# Fail-closed certificate check: exact match only, no fallback to arbitrary directories
elif [ -f "$FULLCHAIN" ] && [ -f "$PRIVKEY" ]; then
    echo "[ssl-bootstrap] Found expected TLS certificate for '$CERT_NAME' at $FULLCHAIN"

    SERVER_NAMES="$APP_HOST"
    if want_www; then
        # openssl's own name matching, so a longer name that merely contains this one doesn't count.
        if openssl x509 -in "$FULLCHAIN" -noout -checkhost "www.$APP_HOST" 2>/dev/null | grep -q "does match certificate"; then
            SERVER_NAMES="$SERVER_NAMES www.$APP_HOST"
        else
            echo "[ssl-bootstrap] Notice: www.$APP_HOST not in certificate SANs; omitting www alias."
        fi
    fi

    echo "[ssl-bootstrap] Activating production HTTPS Nginx configuration for: $SERVER_NAMES"
    render "$SERVER_NAMES localhost" \
        -e "s|\${SSL_CERTIFICATE}|$FULLCHAIN|g" \
        -e "s|\${SSL_CERTIFICATE_KEY}|$PRIVKEY|g"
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

    location = /nginx-health {
        access_log off;
        return 200;
    }

    location / {
        default_type text/plain;
        return 503 "TLS certificate not yet configured. ACME HTTP-01 challenge listener is active.\n";
    }
}
BOOTSTRAP_CONF
fi
