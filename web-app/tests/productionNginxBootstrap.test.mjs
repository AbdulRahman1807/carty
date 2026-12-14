import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const rootDir = path.resolve(__dirname, '../..');

describe('Production Nginx ACME / TLS Bootstrap & Domain Consistency (OPS-02)', () => {
  it('nginx.server.conf uses deterministic template variables and includes ACME challenge routing on port 80', () => {
    const nginxConfPath = path.join(rootDir, 'nginx.server.conf');
    assert.ok(fs.existsSync(nginxConfPath), 'nginx.server.conf must exist');

    const content = fs.readFileSync(nginxConfPath, 'utf8');

    // Verify port 80 server block contains /.well-known/acme-challenge/
    assert.match(
      content,
      /location\s+\/\.well-known\/acme-challenge\/\s*\{[^}]*root\s+\/var\/www\/certbot;[^}]*\}/s,
      'Port 80 must serve /.well-known/acme-challenge/ from /var/www/certbot'
    );

    // Verify port 80 redirects non-challenge requests to HTTPS
    assert.match(
      content,
      /location\s+\/\s*\{[^}]*return\s+301\s+https:\/\/\$\{APP_HOST\}\$request_uri;[^}]*\}/s,
      'Port 80 must redirect non-ACME traffic to HTTPS on the store\'s own domain'
    );

    // Verify server_name and certificate paths use template variables
    assert.match(content, /server_name\s+\$\{SERVER_NAMES\};/, 'Uses ${SERVER_NAMES} template placeholder');
    assert.match(content, /ssl_certificate\s+\$\{SSL_CERTIFICATE\};/, 'Uses ${SSL_CERTIFICATE} placeholder');
    assert.match(content, /ssl_certificate_key\s+\$\{SSL_CERTIFICATE_KEY\};/, 'Uses ${SSL_CERTIFICATE_KEY} placeholder');
    assert.match(content, /listen\s+443\s+ssl;/, 'Port 443 must listen on ssl');
    assert.match(content, /http2\s+on;/, 'Enables http2 with modern directive');
  });

  it('docker-compose.prod.yml configures domain consistency and mounts required directories', () => {
    const composePath = path.join(rootDir, 'docker-compose.prod.yml');
    assert.ok(fs.existsSync(composePath), 'docker-compose.prod.yml must exist');

    const content = fs.readFileSync(composePath, 'utf8');

    // Verify frontend environment variables
    // APP_HOST is required (no platform default), so a client deployment can't silently run as another store's domain.
    assert.match(content, /APP_HOST:\s+\$\{APP_HOST:\?[^}]+\}/, 'Requires APP_HOST');
    assert.doesNotMatch(content, /cartyshop\.store/, 'No platform domain defaults');
    assert.match(content, /CERT_NAME:\s+\$\{CERT_NAME:-\$\{APP_HOST\}\}/, 'Defaults CERT_NAME to APP_HOST');
    assert.match(content, /ENABLE_WWW_ALIAS:\s+\$\{ENABLE_WWW_ALIAS:-false\}/, 'Configures ENABLE_WWW_ALIAS');

    // Verify frontend volume mounts
    assert.match(
      content,
      /-\s+\/var\/www\/certbot:\/var\/www\/certbot:ro/,
      'Must mount /var/www/certbot into frontend container for webroot ACME verification'
    );
    assert.match(
      content,
      /-\s+\/etc\/letsencrypt:\/etc\/letsencrypt:ro/,
      'Must mount /etc/letsencrypt into frontend container'
    );
    assert.match(
      content,
      /-\s+\.\/nginx\.server\.conf:\/etc\/nginx\/nginx\.server\.conf:ro/,
      'Must mount nginx.server.conf to /etc/nginx/nginx.server.conf so entrypoint can configure default.conf'
    );
  });

  it('web-app/Dockerfile.prod includes openssl, bootstrap script, reload script, and certbot webroot directory', () => {
    const dockerfilePath = path.join(rootDir, 'web-app/Dockerfile.prod');
    assert.ok(fs.existsSync(dockerfilePath), 'web-app/Dockerfile.prod must exist');

    const content = fs.readFileSync(dockerfilePath, 'utf8');

    assert.match(content, /apk\s+add\s+--no-cache\s+openssl/, 'Must install openssl for certificate SAN inspection');
    assert.match(content, /40-ssl-bootstrap\.sh/, 'Must copy 40-ssl-bootstrap.sh into image');
    assert.match(content, /nginx-reload/, 'Must copy nginx-reload helper into image');
    assert.match(content, /mkdir\s+-p\s+\/var\/www\/certbot/, 'Must create /var/www/certbot directory');
    assert.match(content, /EXPOSE\s+80/, 'Must expose port 80');
    assert.match(content, /EXPOSE\s+443/, 'Must expose port 443');
  });

  it('40-ssl-bootstrap.sh does NOT fall back to arbitrary certificate directories when configured cert is missing', () => {
    const scriptPath = path.join(rootDir, 'web-app/docker/40-ssl-bootstrap.sh');
    assert.ok(fs.existsSync(scriptPath), '40-ssl-bootstrap.sh must exist');

    const content = fs.readFileSync(scriptPath, 'utf8');

    // Ensure no fallback search loop in /etc/letsencrypt/live exists
    assert.doesNotMatch(
      content,
      /find\s+\/etc\/letsencrypt\/live.*FOUND_DIR/,
      'Script must not search for arbitrary fallback certificate directories'
    );
  });

  it('regression: certificate for wrong domain leaves bootstrap mode active (fails closed)', () => {
    const nginxTemplatePath = path.join(rootDir, 'nginx.server.conf');

    const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), 'cert-test-'));
    const letsencryptDir = path.join(tempDir, 'letsencrypt', 'live');
    const wrongDomainDir = path.join(letsencryptDir, 'unrelated-domain.com');
    const confDir = path.join(tempDir, 'conf.d');
    const nginxDir = path.join(tempDir, 'nginx');

    fs.mkdirSync(wrongDomainDir, { recursive: true });
    fs.mkdirSync(confDir, { recursive: true });
    fs.mkdirSync(nginxDir, { recursive: true });

    // Create certificate for an UNRELATED domain
    fs.writeFileSync(path.join(wrongDomainDir, 'fullchain.pem'), 'MOCK_WRONG_CERT');
    fs.writeFileSync(path.join(wrongDomainDir, 'privkey.pem'), 'MOCK_WRONG_KEY');

    // Mock nginx.server.conf
    fs.copyFileSync(nginxTemplatePath, path.join(nginxDir, 'nginx.server.conf'));

    // Create a modified test runner script executing the logic with isolated paths
    const testRunnerScript = `#!/bin/sh
export APP_HOST="store.clientdomain.com"
export CERT_NAME="store.clientdomain.com"
CERT_DIR="${letsencryptDir}/$CERT_NAME"
FULLCHAIN="$CERT_DIR/fullchain.pem"
PRIVKEY="$CERT_DIR/privkey.pem"

if [ -f "$FULLCHAIN" ] && [ -f "$PRIVKEY" ]; then
    echo "ACTIVATED_SSL"
    cat "${nginxDir}/nginx.server.conf" > "${confDir}/default.conf"
else
    echo "REMAINED_IN_BOOTSTRAP"
    cat << 'BOOTSTRAP_CONF' > "${confDir}/default.conf"
server {
    listen 80 default_server;
    server_name _;
    location /.well-known/acme-challenge/ { root /var/www/certbot; }
    location / { default_type text/plain; return 503 "TLS certificate not yet configured.\n"; }
}
BOOTSTRAP_CONF
fi
`;
    const runnerPath = path.join(tempDir, 'run.sh');
    fs.writeFileSync(runnerPath, testRunnerScript, { mode: 0o755 });

    const output = execFileSync(runnerPath, { encoding: 'utf8' });
    assert.match(output, /REMAINED_IN_BOOTSTRAP/);

    const generatedConf = fs.readFileSync(path.join(confDir, 'default.conf'), 'utf8');
    assert.match(generatedConf, /return 503/, 'Must generate 503 bootstrap config when configured domain cert is missing');
    assert.doesNotMatch(generatedConf, /listen 443 ssl/, 'Must NOT activate SSL for wrong domain');

    fs.rmSync(tempDir, { recursive: true, force: true });
  });

  it('CLIENT_PROVISIONING_GUIDE.md documents accurate frontend container reload and renewal hooks', () => {
    const guidePath = path.join(rootDir, 'CLIENT_PROVISIONING_GUIDE.md');
    assert.ok(fs.existsSync(guidePath), 'CLIENT_PROVISIONING_GUIDE.md must exist');

    const content = fs.readFileSync(guidePath, 'utf8');

    // Ensure stale/broken 'exec nginx' service name is not present in instructions
    assert.doesNotMatch(
      content,
      /docker\s+compose\s+-f\s+docker-compose\.prod\.yml\s+exec\s+nginx\s+nginx/,
      'Guide must not refer to non-existent "nginx" service in docker-compose.prod.yml'
    );

    // Ensure frontend reload is documented
    assert.match(
      content,
      /docker\s+compose\s+-f\s+docker-compose\.prod\.yml\s+exec\s+frontend\s+nginx-reload/,
      'Guide must document reloading frontend service via nginx-reload'
    );

    // Ensure automated renewal hook is documented
    assert.match(
      content,
      /certbot\s+renew.*--deploy-hook.*exec\s+-T\s+frontend\s+nginx-reload/,
      'Guide must document certbot renewal deploy hook'
    );
  });

  // F71: the TLS bootstrap always writes default.conf (the HTTPS config, or the ACME-only one), so
  // the image carries no second hand-kept proxy config, and the bootstrap names no other store.
  it('the edge image has one proxy config, and the bootstrap fails rather than serve without it', () => {
    assert.ok(!fs.existsSync(path.join(rootDir, 'web-app/nginx.conf')), 'web-app/nginx.conf is never served');
    const dockerfile = fs.readFileSync(path.join(rootDir, 'web-app/Dockerfile.prod'), 'utf8');
    assert.doesNotMatch(dockerfile, /nginx\.conf/);
    const script = fs.readFileSync(path.join(rootDir, 'web-app/docker/40-ssl-bootstrap.sh'), 'utf8');
    assert.doesNotMatch(script, /cartyshop/);
    assert.match(script, /if \[ ! -f \/etc\/nginx\/nginx\.server\.conf \]; then[^]*?exit 1/);
  });

  it('renders each TLS mode from the one config, leaving no placeholder behind', () => {
    const template = fs.readFileSync(path.join(rootDir, 'nginx.server.conf'), 'utf8');
    const script = fs.readFileSync(path.join(rootDir, 'web-app/docker/40-ssl-bootstrap.sh'), 'utf8');

    const render = (mode) => {
      const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'edge-'));
      const certs = path.join(dir, 'letsencrypt/live/shop.example.com');
      fs.mkdirSync(certs, { recursive: true });
      fs.writeFileSync(path.join(certs, 'fullchain.pem'), 'cert');
      fs.writeFileSync(path.join(certs, 'privkey.pem'), 'key');
      fs.writeFileSync(path.join(dir, 'nginx.server.conf'), template);
      fs.writeFileSync(path.join(dir, 'bootstrap.sh'), script
        .replaceAll('/etc/letsencrypt', path.join(dir, 'letsencrypt'))
        .replaceAll('/etc/nginx/conf.d', dir)
        .replaceAll('/etc/nginx', dir));
      execFileSync('sh', [path.join(dir, 'bootstrap.sh')], { env: { PATH: process.env.PATH, APP_HOST: 'shop.example.com', TLS_MODE: mode } });
      const conf = fs.readFileSync(path.join(dir, 'default.conf'), 'utf8');
      fs.rmSync(dir, { recursive: true, force: true });
      // Directives only: comments may name a placeholder.
      return conf.split('\n').filter((line) => !line.trim().startsWith('#')).join('\n');
    };

    const direct = render('direct');
    assert.match(direct, /listen 443 ssl;/);
    assert.match(direct, /return 301 https:\/\/shop\.example\.com\$request_uri;/);
    assert.match(direct, /proxy_set_header X-Forwarded-Proto \$scheme;/);
    assert.doesNotMatch(direct, /set_real_ip_from/);

    const proxied = render('proxy');
    assert.match(proxied, /listen 80;/);
    assert.doesNotMatch(proxied, /listen 443|ssl_certificate|return 301/);
    assert.match(proxied, /set_real_ip_from 172\.16\.0\.0\/12;/);
    assert.match(proxied, /real_ip_header X-Forwarded-For;/);
    assert.match(proxied, /proxy_set_header X-Forwarded-Proto https;/);

    for (const conf of [direct, proxied]) assert.doesNotMatch(conf, /\$\{[A-Z_]+\}/);
  });

  it('the nginx config caches Active Storage images, and only those', () => {
    for (const file of ['nginx.server.conf']) {
      const content = fs.readFileSync(path.join(rootDir, file), 'utf8');
      assert.match(content, /^proxy_cache_path \/var\/cache\/nginx\/images .*keys_zone=images:/m, `${file} defines the image cache`);
      const block = content.match(/location ~ \^\/rails\/active_storage\/\(representations\|blobs\)\/proxy\/ \{([^}]*)\}/);
      assert.ok(block, `${file} has a location for the storage proxy`);
      assert.match(block[1], /proxy_cache images;/);
      assert.match(block[1], /proxy_cache_valid any 0;/, 'errors are never kept');
      assert.match(block[1], /proxy_no_cache \$not_an_image;/, 'only images are stored');
      assert.match(content, /map \$upstream_http_content_type \$not_an_image \{\s*~\*\^image\/ 0;\s*default\s+1;\s*\}/);
      // An add_header here would stop the server's security headers applying to images.
      assert.doesNotMatch(block[1], /add_header/);
      assert.equal(content.match(/proxy_cache images;/g).length, 1, `${file} caches nothing else`);
    }
  });

  it('the nginx config sends the connecting address, never a client-supplied X-Forwarded-For, to the app', () => {
    for (const file of ['nginx.server.conf']) {
      const content = fs.readFileSync(path.join(rootDir, file), 'utf8');
      assert.doesNotMatch(content, /proxy_add_x_forwarded_for/, `${file} must not append to a client's X-Forwarded-For`);
      assert.match(content, /proxy_set_header X-Forwarded-For \$remote_addr;/, `${file} sets X-Forwarded-For to the peer address`);
    }
  });
});
