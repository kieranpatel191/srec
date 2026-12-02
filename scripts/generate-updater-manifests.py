#!/usr/bin/env python3
"""Generate signed Sparkle appcast.xml, latest.json, and release.json for SREC."""
import argparse
import datetime
import email.utils
import hashlib
import html
import json
import os
from pathlib import Path
import re
import subprocess
import sys


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def sign_archive_ed25519(sign_bin: Path, key_file: Path, archive: Path) -> tuple[str, int]:
    if not sign_bin.exists():
        raise SystemExit(f"Sparkle sign_update binary not found: {sign_bin}")
    if not key_file.exists():
        raise SystemExit(f"Ed25519 private key file not found: {key_file}")

    proc = subprocess.run(
        [str(sign_bin), "--ed-key-file", str(key_file), str(archive)],
        check=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    output = (proc.stdout + "\n" + proc.stderr).strip()
    sig_match = re.search(r'sparkle:edSignature="([^"]+)"', output)
    len_match = re.search(r'length="(\d+)"', output)
    if not sig_match:
        raise SystemExit(f"Failed to parse sparkle:edSignature from sign_update output:\n{output}")
    length = int(len_match.group(1)) if len_match else archive.stat().st_size
    return sig_match.group(1), length


def build_appcast_xml(
    *,
    domain: str,
    version: str,
    build: str,
    min_os: str,
    zip_name: str,
    zip_size: int,
    ed_signature: str,
    zip_sha256: str,
    highlights: list[str],
    pub_date: str,
) -> str:
    items_html = "".join(f"<li>{html.escape(line)}</li>" for line in highlights)
    notes_html = (
        f"<h3>SREC v{html.escape(version)}（Build {html.escape(build)}）</h3>"
        f"<ul>{items_html}</ul>"
        f"<p style=\"color:#6e6e73;font-size:12px;\">SHA-256: {html.escape(zip_sha256)}</p>"
    )
    enclosure_url = f"https://{domain}/updater/{zip_name}"
    return f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <title>SREC 更新源</title>
    <link>https://{domain}/</link>
    <description>SREC macOS 原生录屏与自动剪辑工具官方签名更新源</description>
    <language>zh-CN</language>
    <item>
      <title>SREC {html.escape(version)}</title>
      <pubDate>{pub_date}</pubDate>
      <sparkle:version>{html.escape(build)}</sparkle:version>
      <sparkle:shortVersionString>{html.escape(version)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{html.escape(min_os)}</sparkle:minimumSystemVersion>
      <description><![CDATA[{notes_html}]]></description>
      <enclosure url="{html.escape(enclosure_url)}" length="{zip_size}" type="application/octet-stream" sparkle:edSignature="{html.escape(ed_signature)}" />
    </item>
  </channel>
</rss>
"""


def main():
    parser = argparse.ArgumentParser(description="Sign SREC update archive and generate appcast.xml + latest.json + release.json")
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--zip", dest="zip_path", required=True)
    parser.add_argument("--dmg", dest="dmg_path", required=True)
    parser.add_argument("--domain", default="srec.sopc.club")
    parser.add_argument("--min-os", default="14.0")
    parser.add_argument("--key-file", default=os.path.expanduser("~/.config/appops/keys/srec-sparkle-ed25519.key"))
    parser.add_argument("--pub-key", required=True)
    parser.add_argument("--sign-bin", required=True)
    parser.add_argument("--release-json", required=True)
    parser.add_argument("--out-dir", required=True)
    args = parser.parse_args()

    zip_path = Path(args.zip_path).resolve()
    dmg_path = Path(args.dmg_path).resolve()
    release_json_path = Path(args.release_json).resolve()
    out_dir = Path(args.out_dir).resolve()
    out_dir.mkdir(parents=True, exist_ok=True)

    if not zip_path.exists():
        raise SystemExit(f"Missing Sparkle update archive: {zip_path}")
    if not dmg_path.exists():
        raise SystemExit(f"Missing DMG installer: {dmg_path}")

    existing_release = json.loads(release_json_path.read_text(encoding="utf-8")) if release_json_path.exists() else {}
    highlights = existing_release.get("highlights") or [
        "新增自建 VPS 应用内一键自动更新（Sparkle 2 + Ed25519 非对称签名 + SHA-256 双重校验）",
        "支持启动静默检查、手动检查、只读路径降级提示、重启前安全保存状态与更新后首次启动展示更新说明",
        "修复提词器语音跟读授权回调在后台线程触发主线程断言闪退的问题",
        "正式采用 Developer ID 签名与 Apple 公证，下载后可直接顺滑运行",
    ]

    ed_sig, zip_size = sign_archive_ed25519(Path(args.sign_bin), Path(args.key_file), zip_path)
    zip_sha256 = sha256_file(zip_path)
    dmg_sha256 = sha256_file(dmg_path)
    dmg_size = dmg_path.stat().st_size
    today = datetime.date.today().isoformat()
    pub_date = email.utils.format_datetime(datetime.datetime.now(datetime.timezone.utc))

    appcast_xml = build_appcast_xml(
        domain=args.domain,
        version=args.version,
        build=args.build,
        min_os=args.min_os,
        zip_name=zip_path.name,
        zip_size=zip_size,
        ed_signature=ed_sig,
        zip_sha256=zip_sha256,
        highlights=highlights,
        pub_date=pub_date,
    )
    appcast_path = out_dir / "appcast.xml"
    appcast_path.write_text(appcast_xml, encoding="utf-8")

    notes_md = "\n".join(f"- {item}" for item in highlights)
    latest_manifest = {
        "name": "SREC",
        "version": args.version,
        "build": args.build,
        "releaseDate": today,
        "minOS": args.min_os,
        "url": f"https://{args.domain}/updater/{zip_path.name}",
        "dmgUrl": f"https://{args.domain}/downloads/{dmg_path.name}",
        "appcastUrl": f"https://{args.domain}/updater/appcast.xml",
        "size": zip_size,
        "sha256": zip_sha256,
        "ed25519Signature": ed_sig,
        "publicKey": args.pub_key,
        "highlights": highlights,
        "releaseNotesMarkdown": notes_md,
    }
    latest_json_path = out_dir / "latest.json"
    latest_json_path.write_text(json.dumps(latest_manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    existing_release.update({
        "name": "SREC",
        "version": args.version,
        "build": args.build,
        "releaseDate": today,
        "platform": "macOS 14.0+ (Apple Silicon)",
        "license": "MIT 开源免费",
        "downloadUrl": f"./downloads/{dmg_path.name}",
        "fileName": dmg_path.name,
        "fileSize": f"{dmg_size / 1_048_576:.1f} MB",
        "sha256": dmg_sha256,
        "signing": "Developer ID Application + Apple notarization (stapled)",
        "updaterAppcastUrl": f"https://{args.domain}/updater/appcast.xml",
        "updaterManifestUrl": f"https://{args.domain}/updater/latest.json",
        "updaterZipFileName": zip_path.name,
        "updaterZipSha256": zip_sha256,
        "ed25519PublicKey": args.pub_key,
        "highlights": highlights,
    })
    release_json_path.write_text(json.dumps(existing_release, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    print(f"Generated {appcast_path}")
    print(f"Generated {latest_json_path}")
    print(f"Updated   {release_json_path}")
    print(f"ZIP SHA256: {zip_sha256}")
    print(f"DMG SHA256: {dmg_sha256}")


if __name__ == "__main__":
    main()
