#!/usr/bin/env python3
"""AppOps static website + Sparkle self-hosted auto-updater + macOS DMG deployment for SREC (srec.sopc.club)."""
import gzip
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
WEBSITE = ROOT / "website"
INDEX = WEBSITE / "index.html"
RELEASE_JSON = WEBSITE / "release.json"
ASSETS = WEBSITE / "assets"
DOWNLOADS = WEBSITE / "downloads"
UPDATER = WEBSITE / "updater"
APPCAST_XML = UPDATER / "appcast.xml"
LATEST_JSON = UPDATER / "latest.json"

HOST = "my-vps"
VPS_IP = "8.217.100.146"
SLUG = "srec"
SITE = f"/var/www/appops-sites/{SLUG}"
DOMAIN = "srec.sopc.club"
DNS_SCRIPT = os.path.expanduser("~/.skywebssh/bin/aliyun-dns.py")
DNS_PROFILE = "sopc-club"
DNS_RR = "srec"


def run(*args, check=True):
    return subprocess.run(args, check=check, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def load_release():
    return json.loads(RELEASE_JSON.read_text(encoding="utf-8"))


def load_latest_manifest():
    if not LATEST_JSON.exists():
        return None
    return json.loads(LATEST_JSON.read_text(encoding="utf-8"))


def version():
    rel = load_release()
    digest_src = INDEX.read_bytes() + RELEASE_JSON.read_bytes()
    if LATEST_JSON.exists():
        digest_src += LATEST_JSON.read_bytes()
    h = hashlib.sha256(digest_src).hexdigest()[:12]
    return f"{rel['version']}-{h}"


def check():
    if not INDEX.exists():
        raise ValueError(f"Missing {INDEX}")
    html = INDEX.read_text(encoding="utf-8")
    for forbidden in ("Harbor", "2.8.0", "2.7.3", "Lorem ipsum"):
        if forbidden in html:
            raise ValueError(f"Template contamination found: {forbidden}")
    rel = load_release()
    dmg = DOWNLOADS / rel["fileName"]
    if not dmg.exists():
        raise ValueError(f"Missing DMG artifact: {dmg}")
    actual_sha = sha256_file(dmg)
    if rel.get("sha256") and rel["sha256"] != actual_sha:
        raise ValueError(f"DMG SHA-256 mismatch: {actual_sha} != {rel['sha256']}")

    updater_summary = "updater=none"
    if APPCAST_XML.exists() and LATEST_JSON.exists():
        ET.fromstring(APPCAST_XML.read_text(encoding="utf-8"))
        latest = load_latest_manifest()
        zip_name = Path(latest["url"]).name
        zip_path = UPDATER / zip_name
        if not zip_path.exists():
            raise ValueError(f"Missing Sparkle update archive: {zip_path}")
        zip_sha = sha256_file(zip_path)
        if latest.get("sha256") != zip_sha:
            raise ValueError(f"Updater ZIP SHA-256 mismatch: {zip_sha} != {latest.get('sha256')}")
        if not latest.get("ed25519Signature") or not latest.get("publicKey"):
            raise ValueError("Missing Ed25519 signature or publicKey in latest.json")
        updater_summary = f"updater={zip_name} ({zip_path.stat().st_size} bytes, ed25519=OK)"

    assets = [p for p in ASSETS.iterdir() if p.is_file() and p.suffix.lower() in {".png", ".jpg", ".jpeg", ".webp", ".svg"}]
    print(f"OK version={rel['version']} assets={len(assets)} dmg={dmg.name} ({dmg.stat().st_size} bytes) {updater_summary}")


def ensure_dns():
    res = run("python3", DNS_SCRIPT, "--profile", DNS_PROFILE, "upsert-a", DNS_RR, VPS_IP)
    print("DNS:", res.stdout.strip())


def ensure_nginx_and_tls():
    http_conf = f"""# managed-by-appops: {SLUG}
server {{
    listen 80;
    listen [::]:80;
    server_name {DOMAIN};
    location ^~ /.well-known/acme-challenge/ {{ root {SITE}/acme; }}
    location / {{ return 301 https://{DOMAIN}$request_uri; }}
}}
"""
    full_conf = f"""# managed-by-appops: {SLUG}
server {{
    listen 80;
    listen [::]:80;
    server_name {DOMAIN};
    location ^~ /.well-known/acme-challenge/ {{ root {SITE}/acme; }}
    location / {{ return 301 https://{DOMAIN}$request_uri; }}
}}
server {{
    listen 443 ssl;
    listen [::]:443 ssl;
    server_name {DOMAIN};

    ssl_certificate /etc/letsencrypt/live/{DOMAIN}/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/{DOMAIN}/privkey.pem;
    include /etc/letsencrypt/options-ssl-nginx.conf;
    ssl_dhparam /etc/letsencrypt/ssl-dhparams.pem;

    add_header X-Content-Type-Options "nosniff" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;

    root {SITE}/current;

    location = / {{ rewrite ^ /index.html last; }}
    location = /index.html {{
        gzip_static on;
        gzip_vary on;
        add_header Cache-Control "no-cache";
        try_files $uri =404;
    }}
    location = /release.json {{
        add_header Cache-Control "no-cache";
        try_files $uri =404;
    }}
    location = /updater/appcast.xml {{
        root {SITE};
        default_type application/xml;
        add_header Cache-Control "no-cache, must-revalidate";
        try_files $uri =404;
    }}
    location = /updater/latest.json {{
        root {SITE};
        default_type application/json;
        add_header Cache-Control "no-cache, must-revalidate";
        try_files $uri =404;
    }}
    location /updater/ {{
        root {SITE};
        add_header Cache-Control "public, max-age=604800";
        try_files $uri =404;
    }}
    location /assets/ {{
        root {SITE};
        add_header Cache-Control "public, max-age=86400";
        try_files $uri =404;
    }}
    location /downloads/ {{
        root {SITE};
        add_header Cache-Control "public, max-age=604800";
        add_header Content-Disposition "attachment";
        try_files $uri =404;
    }}
    location = /favicon.ico {{
        alias {SITE}/assets/srec-icon-128.png;
    }}
    location / {{ return 404; }}
}}
"""
    has_cert = run("ssh", HOST, f"test -f /etc/letsencrypt/live/{DOMAIN}/fullchain.pem", check=False).returncode == 0
    if not has_cert:
        print(f"Issuing Let's Encrypt certificate for {DOMAIN}...")
        setup_http = (
            f"set -eu; mkdir -p {SITE}/acme; "
            f"cat > /etc/nginx/sites-available/{DOMAIN} <<'EOF'\n{http_conf}EOF\n"
            f"ln -sf /etc/nginx/sites-available/{DOMAIN} /etc/nginx/sites-enabled/{DOMAIN}; "
            f"nginx -t && systemctl reload nginx; "
            f"certbot certonly --webroot -w {SITE}/acme -d {DOMAIN} --non-interactive --agree-tos --register-unsafely-without-email"
        )
        res = run("ssh", HOST, setup_http)
        print(res.stdout.strip())

    apply_https = (
        f"set -eu; "
        f"cat > /etc/nginx/sites-available/{DOMAIN} <<'EOF'\n{full_conf}EOF\n"
        f"ln -sf /etc/nginx/sites-available/{DOMAIN} /etc/nginx/sites-enabled/{DOMAIN}; "
        f"nginx -t && systemctl reload nginx"
    )
    run("ssh", HOST, apply_https)
    print(f"Nginx HTTPS active for {DOMAIN}")


def sync_large_file(local_path: Path, remote_path: str, expected_sha: str):
    check_cmd = (
        f"if [ -f '{remote_path}' ] && [ \"$(sha256sum '{remote_path}' | cut -d' ' -f1)\" = '{expected_sha}' ]; "
        f"then echo REUSED; else echo NEED_UPLOAD; fi"
    )
    state = run("ssh", HOST, check_cmd).stdout.strip()
    if "REUSED" in state:
        print(f"Reused remote {remote_path} (SHA-256 matched)")
    else:
        print(f"Uploading {local_path.name} ({local_path.stat().st_size / 1_048_576:.1f} MB) -> {remote_path} ...")
        run("rsync", "-az", "--partial", str(local_path), f"{HOST}:{remote_path}")


def publish():
    check()
    rel = load_release()
    html_bytes = INDEX.read_bytes()
    digest = hashlib.sha256(html_bytes).hexdigest()[:20]
    dmg_path = DOWNLOADS / rel["fileName"]
    dmg_sha = sha256_file(dmg_path)

    ensure_dns()

    edition = f"{SITE}/deployments/{digest}"
    run("ssh", HOST, f"mkdir -p {edition} {SITE}/assets {SITE}/downloads {SITE}/updater {SITE}/acme")

    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        (work / "index.html").write_bytes(html_bytes)
        (work / "index.html.gz").write_bytes(gzip.compress(html_bytes, mtime=0))
        (work / "release.json").write_bytes(RELEASE_JSON.read_bytes())

        run("rsync", "-az", "--delete", str(ASSETS) + "/", f"{HOST}:{SITE}/assets/")
        sync_large_file(dmg_path, f"{SITE}/downloads/{dmg_path.name}", dmg_sha)

        updater_verify_cmd = ""
        if APPCAST_XML.exists() and LATEST_JSON.exists():
            latest = load_latest_manifest()
            zip_name = Path(latest["url"]).name
            zip_path = UPDATER / zip_name
            zip_sha = sha256_file(zip_path)
            sync_large_file(zip_path, f"{SITE}/updater/{zip_name}", zip_sha)
            run(
                "rsync", "-az",
                str(APPCAST_XML),
                str(LATEST_JSON),
                f"{HOST}:{SITE}/updater/",
            )
            updater_verify_cmd = f"test \"$(sha256sum {SITE}/updater/{zip_name} | cut -d' ' -f1)\" = \"{zip_sha}\"; "

        run(
            "rsync", "-az",
            str(work / "index.html"),
            str(work / "index.html.gz"),
            str(work / "release.json"),
            f"{HOST}:{edition}/",
        )

    activate = (
        f"set -eu; cd {SITE}; "
        f"test \"$(sha256sum {edition}/index.html | cut -d' ' -f1)\" = \"{hashlib.sha256(html_bytes).hexdigest()}\"; "
        f"test \"$(sha256sum {SITE}/downloads/{dmg_path.name} | cut -d' ' -f1)\" = \"{dmg_sha}\"; "
        f"{updater_verify_cmd}"
        f"ln -s {edition} current.{digest}.$$; "
        f"mv -Tf current.{digest}.$$ current"
    )
    run("ssh", HOST, activate)
    ensure_nginx_and_tls()
    print(f"Activated https://{DOMAIN}/ (digest={digest}, dmg={dmg_path.name})")


def verify():
    rel = load_release()
    expected_html_sha = hashlib.sha256(INDEX.read_bytes()).hexdigest()
    dmg_path = DOWNLOADS / rel["fileName"]
    expected_bytes = dmg_path.stat().st_size

    def curl_get(path: str):
        return subprocess.check_output([
            "curl", "--fail", "--silent", "--show-error", "--compressed",
            "--resolve", f"{DOMAIN}:443:{VPS_IP}",
            "--retry", "2", "--max-time", "30",
            f"https://{DOMAIN}{path}"
        ])

    def curl_head(path: str):
        return subprocess.check_output([
            "curl", "--fail", "--silent", "--show-error", "-I",
            "--resolve", f"{DOMAIN}:443:{VPS_IP}",
            "--max-time", "20",
            f"https://{DOMAIN}{path}"
        ]).decode("utf-8", errors="replace")

    html_out = curl_get("/")
    if hashlib.sha256(html_out).hexdigest() != expected_html_sha:
        raise ValueError("Live HTTPS index.html differs from local website/index.html")

    live_rel = json.loads(curl_get("/release.json").decode("utf-8"))
    if live_rel.get("version") != rel["version"]:
        raise ValueError(f"Live release.json version mismatch: {live_rel.get('version')}")

    head_dmg = curl_head(f"/downloads/{dmg_path.name}")
    if f"content-length: {expected_bytes}" not in head_dmg.lower():
        raise ValueError(f"Live DMG Content-Length mismatch; expected {expected_bytes}\n{head_dmg}")

    updater_msg = ""
    if APPCAST_XML.exists() and LATEST_JSON.exists():
        local_latest = load_latest_manifest()
        live_appcast = curl_get("/updater/appcast.xml").decode("utf-8")
        ET.fromstring(live_appcast)
        if local_latest["ed25519Signature"] not in live_appcast:
            raise ValueError("Live appcast.xml missing expected sparkle:edSignature")
        live_latest = json.loads(curl_get("/updater/latest.json").decode("utf-8"))
        if live_latest.get("sha256") != local_latest["sha256"] or live_latest.get("version") != local_latest["version"]:
            raise ValueError("Live latest.json mismatch with local manifest")
        zip_name = Path(local_latest["url"]).name
        zip_bytes = (UPDATER / zip_name).stat().st_size
        head_zip = curl_head(f"/updater/{zip_name}")
        if f"content-length: {zip_bytes}" not in head_zip.lower():
            raise ValueError(f"Live updater ZIP Content-Length mismatch; expected {zip_bytes}\n{head_zip}")
        updater_msg = f", appcast.xml OK, latest.json OK, {zip_name} ({zip_bytes} bytes) HTTP 200 OK"

    print(f"VERIFIED https://{DOMAIN}/ (index OK, release v{rel['version']} OK, DMG {expected_bytes} bytes OK{updater_msg})")


def main():
    if len(sys.argv) != 2:
        raise SystemExit("Usage: site.py <version|check|publish|verify>")
    action = sys.argv[1]
    if action == "version":
        print(version())
    elif action == "check":
        check()
    elif action == "publish":
        publish()
    elif action == "verify":
        verify()
    else:
        raise SystemExit(f"Unknown action: {action}")


if __name__ == "__main__":
    main()
