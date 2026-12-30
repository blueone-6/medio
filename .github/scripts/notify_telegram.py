#!/usr/bin/env python3
"""Send a GitHub Release announcement to a Telegram channel or group."""

from __future__ import annotations

import html
import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.request


MAX_BODY_CHARS = 3000
TELEGRAM_MAX_CHARS = 4096


def fetch_release(repo: str, tag: str) -> dict:
    cmd = [
        "gh",
        "release",
        "view",
        "--repo",
        repo,
        "--json",
        "tagName,name,url,body,assets,isDraft,isPrerelease",
    ]
    if tag:
        cmd.insert(3, tag)

    result = subprocess.run(cmd, capture_output=True, text=True)
    if result.returncode != 0:
        err = (result.stderr or result.stdout).strip()
        raise RuntimeError(f"Failed to fetch GitHub Release metadata: {err}")
    return json.loads(result.stdout)


def format_body(raw_body: str, limit: int = MAX_BODY_CHARS) -> str:
    text = (raw_body or "").replace("\r\n", "\n").strip()
    if not text:
        return ""
    text = re.sub(r"\n{3,}", "\n\n", text)
    if len(text) > limit:
        text = text[:limit].rstrip() + "\n..."
    return html.escape(text, quote=False)


def build_message(release: dict, project_name: str) -> str:
    tag = (release.get("tagName") or "").strip()
    title = (release.get("name") or tag).strip()
    url = (release.get("url") or "").strip()
    is_prerelease = bool(release.get("isPrerelease"))
    assets = release.get("assets") or []

    badge = "🧪" if is_prerelease else "🚀"
    if title == tag or not title:
        header = f"{badge} <b>{html.escape(project_name, quote=False)} {html.escape(tag, quote=False)}</b>"
    else:
        header = (
            f"{badge} <b>{html.escape(project_name, quote=False)} {html.escape(title, quote=False)}</b>"
            f" (<code>{html.escape(tag, quote=False)}</code>)"
        )

    asset_names = [
        str(asset.get("name", "")).strip()
        for asset in assets
        if isinstance(asset, dict) and str(asset.get("name", "")).strip()
    ]
    asset_block = ""
    if asset_names:
        asset_lines = "\n".join(
            f"• <code>{html.escape(name)}</code>" for name in asset_names[:10]
        )
        asset_block = f"📦 <b>安装包</b>\n{asset_lines}"

    link_block = ""
    if url:
        safe_url = html.escape(url, quote=True)
        link_block = f'🔗 <a href="{safe_url}">查看更新详情与下载</a>'

    raw_body = release.get("body") or ""

    def render(body_limit: int) -> str:
        sections = [header]
        body_text = format_body(raw_body, limit=body_limit) if body_limit > 0 else ""
        if body_text:
            sections.append(body_text)
        if asset_block:
            sections.append(asset_block)
        if link_block:
            sections.append(link_block)
        return "\n\n".join(sections)

    limit = MAX_BODY_CHARS
    message = render(limit)
    while len(message) > TELEGRAM_MAX_CHARS and limit > 200:
        limit = max(200, limit - 400)
        message = render(limit)
    if len(message) > TELEGRAM_MAX_CHARS:
        message = render(0)
    return message


def send_telegram_message(token: str, chat_id: str, text: str) -> None:
    payload = {
        "chat_id": chat_id,
        "text": text,
        "parse_mode": "HTML",
        "disable_web_page_preview": True,
    }
    data = json.dumps(payload).encode("utf-8")
    url = f"https://api.telegram.org/bot{token}/sendMessage"
    req = urllib.request.Request(
        url,
        data=data,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=20) as resp:
            body = resp.read().decode("utf-8", errors="replace")
            parsed = json.loads(body)
            if not parsed.get("ok"):
                desc = parsed.get("description") or "unknown error"
                raise RuntimeError(f"Telegram API rejected message: {desc}")
    except urllib.error.HTTPError as exc:
        detail = exc.read().decode("utf-8", errors="replace")
        try:
            desc = json.loads(detail).get("description") or detail
        except json.JSONDecodeError:
            desc = detail
        raise RuntimeError(f"Telegram API HTTP {exc.code}: {desc}") from None
    except urllib.error.URLError as exc:
        raise RuntimeError(f"Network error calling Telegram API: {exc.reason}") from None


def main() -> int:
    token = (os.environ.get("TELEGRAM_BOT_TOKEN") or "").strip()
    chat_id = (os.environ.get("TELEGRAM_CHAT_ID") or "").strip()
    allow_skip = (os.environ.get("ALLOW_SKIP_WHEN_UNCONFIGURED") or "").lower() == "true"

    if not token or not chat_id:
        missing = [
            name
            for name, val in (
                ("TELEGRAM_BOT_TOKEN", token),
                ("TELEGRAM_CHAT_ID", chat_id),
            )
            if not val
        ]
        msg = f"Missing required secrets: {', '.join(missing)}"
        if allow_skip:
            print(f"::notice::{msg}; skipping Telegram notification.")
            return 0
        print(f"::error::{msg}", file=sys.stderr)
        return 1

    repo = (os.environ.get("GH_REPO") or os.environ.get("GITHUB_REPOSITORY") or "").strip()
    tag = (os.environ.get("RELEASE_TAG") or "").strip()
    project_name = (os.environ.get("PROJECT_NAME") or "Medio").strip()

    if not repo:
        print("::error::GH_REPO / GITHUB_REPOSITORY is not set.", file=sys.stderr)
        return 1

    release = fetch_release(repo, tag)
    if release.get("isDraft"):
        print("::notice::Target release is a draft; skipping Telegram notification.")
        return 0

    message = build_message(release, project_name)
    send_telegram_message(token, chat_id, message)
    print(f"Sent Telegram notification for {release.get('tagName') or tag} to {chat_id}.")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:  # noqa: BLE001
        print(f"::error::{exc}", file=sys.stderr)
        sys.exit(1)
