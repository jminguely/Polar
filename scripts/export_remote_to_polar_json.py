#!/usr/bin/env python3
"""
Export all data from a running Polar Docker server via its existing `/api/v1/*` REST API
into a self-contained `polar-export.json` file ready for Polar CloudKit v2 import.

Works against any already-deployed Polar v2 Docker server without needing SSH or redeployment.
Reads `--url` / `--api-key` or falls back to Polar's macOS UserDefaults (`ch.minguely.polar`).

Usage:
    python3 scripts/export_remote_to_polar_json.py -o polar-export.json
    python3 scripts/export_remote_to_polar_json.py --url https://polar.example.com --api-key SECRET -o polar-export.json
"""

import argparse
import json
import subprocess
import sys
import urllib.error
import urllib.request
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, List, Optional


def _read_mac_default(key: str) -> Optional[str]:
    try:
        out = subprocess.check_output(
            ["defaults", "read", "ch.minguely.polar", key],
            stderr=subprocess.DEVNULL,
            text=True,
        ).strip()
        return out or None
    except Exception:
        return None


def _api_get(base_url: str, api_key: str, path: str) -> Any:
    url = base_url.rstrip("/") + "/api/v1" + path
    req = urllib.request.Request(
        url,
        headers={
            "Authorization": f"Bearer {api_key}",
            "X-Api-Key": api_key,
            "Accept": "application/json",
            "User-Agent": "Polar-Exporter/1.0",
        },
    )
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.loads(resp.read().decode("utf-8"))


def export_remote(base_url: str, api_key: str) -> Dict[str, Any]:
    # 1. Try the native /sync/export endpoint first if already deployed
    try:
        data = _api_get(base_url, api_key, "/sync/export")
        if isinstance(data, dict) and data.get("format") == "polar-backup":
            return data
    except urllib.error.HTTPError as e:
        if e.code != 404:
            raise

    # 2. Fall back to standard /api/v1 endpoints already present on every Polar Docker server
    pull = _api_get(base_url, api_key, "/sync/pull")

    try:
        all_podcasts = _api_get(base_url, api_key, "/podcasts?subscribed_only=false")
    except Exception:
        all_podcasts = pull.get("subscriptions", []) + pull.get("referenced_podcasts", [])

    # Deduplicate podcasts by id
    pods_by_id: Dict[int, Dict[str, Any]] = {}
    for p in all_podcasts:
        pods_by_id[int(p["id"])] = p
    for p in pull.get("subscriptions", []) + pull.get("referenced_podcasts", []):
        pods_by_id.setdefault(int(p["id"]), p)

    podcasts_payload = [
        {
            "id": int(p["id"]),
            "title": p.get("title") or "Untitled Podcast",
            "feed_url": p.get("feed_url") or "",
            "artwork_url": p.get("artwork_url"),
            "itunes_id": p.get("itunes_id"),
            "website_url": p.get("website_url"),
            "subscribed": bool(p.get("subscribed", False)),
            "sync_order": p.get("sync_order") or "oldest_first",
            "sync_limit": int(p.get("sync_limit") or 5),
            "sync_start_after_guid": p.get("sync_start_after_guid"),
            "created_at": p.get("created_at"),
            "listened_count": int(p.get("listened_count") or 0),
        }
        for _, p in sorted(pods_by_id.items())
    ]

    # Journal entries (with nested bookmarks)
    journal_entries = []
    for e in pull.get("journal_entries", []):
        is_skip = bool(e.get("is_skipped") or e.get("completion_type") == "skipped")
        journal_entries.append({
            "id": e.get("id"),
            "podcast_id": int(e.get("podcast_id") or 0),
            "podcast_title": e.get("podcast_title") or "Podcast",
            "podcast_artwork_url": e.get("podcast_artwork_url"),
            "episode_guid": e.get("episode_guid") or "",
            "episode_title": e.get("episode_title") or "Episode",
            "completion_type": "skipped" if is_skip else (e.get("completion_type") or "finished"),
            "is_skipped": is_skip,
            "episode_duration_secs": e.get("episode_duration_secs"),
            "time_listened_secs": e.get("time_listened_secs"),
            "rating": e.get("rating"),
            "personal_note": e.get("personal_note"),
            "played_at": e.get("played_at"),
            "bookmarks": [
                {
                    "id": b.get("id"),
                    "timestamp_secs": int(b.get("timestamp_secs") or 0),
                    "label": b.get("label") or "",
                    "created_at": b.get("created_at"),
                }
                for b in (e.get("bookmarks") or [])
            ],
        })

    # Episode progress
    progress_payload = [
        {
            "podcast_id": int(pr.get("podcast_id") or 0),
            "episode_guid": pr.get("episode_guid") or "",
            "progress_secs": float(pr.get("progress_secs") or 0),
            "duration_secs": pr.get("duration_secs"),
            "updated_at": pr.get("updated_at"),
        }
        for pr in (pull.get("episode_progress") or [])
        if float(pr.get("progress_secs") or 0) > 0
    ]

    # Queue items
    queue_payload = [
        {
            "id": q.get("id"),
            "podcast_id": int(q.get("podcast_id") or 0),
            "podcast_title": q.get("podcast_title") or "Podcast",
            "podcast_artwork_url": q.get("podcast_artwork_url"),
            "episode_guid": q.get("episode_guid") or "",
            "episode_title": q.get("episode_title") or "Episode",
            "enclosure_url": q.get("enclosure_url"),
            "duration_secs": q.get("duration_secs"),
            "position": int(q.get("position") or 0),
            "progress_secs": int(q.get("progress_secs") or 0),
            "added_at": q.get("added_at"),
        }
        for q in (pull.get("queue_items") or [])
    ]

    # Playlists + details
    playlists_payload: List[Dict[str, Any]] = []
    try:
        pl_list = _api_get(base_url, api_key, "/playlists")
        for pl in pl_list:
            uuid = pl["uuid"]
            detail = _api_get(base_url, api_key, f"/playlists/{uuid}")
            playlists_payload.append({
                "uuid": uuid,
                "title": detail.get("title") or "Playlist",
                "description": detail.get("description"),
                "is_smart": bool(detail.get("is_smart", False)),
                "smart_rules": detail.get("smart_rules"),
                "auto_remove_finished": bool(detail.get("auto_remove_finished", False)),
                "last_played_episode_guid": detail.get("last_played_episode_guid"),
                "last_played_position_secs": float(detail.get("last_played_position_secs") or 0),
                "created_at": detail.get("created_at"),
                "updated_at": detail.get("updated_at"),
                "episodes": [
                    {
                        "episode_guid": ep.get("episode_guid") or "",
                        "episode_title": ep.get("episode_title") or "Episode",
                        "podcast_id": ep.get("podcast_id"),
                        "podcast_title": ep.get("podcast_title") or "Podcast",
                        "podcast_artwork_url": ep.get("podcast_artwork_url"),
                        "enclosure_url": ep.get("enclosure_url"),
                        "duration_secs": ep.get("duration_secs"),
                        "position": int(ep.get("position") or 0),
                        "is_completed": bool(ep.get("is_completed", False)),
                        "added_at": ep.get("added_at"),
                    }
                    for ep in (detail.get("episodes") or [])
                ],
            })
    except Exception as e:
        print(f"Notice: could not fetch playlists ({e})", file=sys.stderr)

    # Dismissed inbox items (if supported)
    dismissed_payload: List[Dict[str, Any]] = []
    try:
        inbox_all = _api_get(base_url, api_key, "/inbox?include_dismissed=true")
        for item in inbox_all:
            if item.get("is_dismissed"):
                dismissed_payload.append({
                    "podcast_id": int(item.get("podcast_id") or 0),
                    "episode_guid": item.get("episode_guid") or "",
                    "dismissed_at": item.get("discovered_at"),
                })
    except Exception:
        pass

    return {
        "format": "polar-backup",
        "version": 1,
        "exported_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "podcasts": podcasts_payload,
        "journal_entries": journal_entries,
        "episode_progress": progress_payload,
        "queue_items": queue_payload,
        "playlists": playlists_payload,
        "dismissed_episodes": dismissed_payload,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Export data from a live Polar Docker server to polar-export.json")
    parser.add_argument("--url", help="Polar server URL (defaults to macOS Polar app setting)")
    parser.add_argument("--api-key", help="Polar API key (defaults to macOS Polar app setting)")
    parser.add_argument("-o", "--output", default="polar-export.json", help="Output JSON file path")
    args = parser.parse_args()

    url = args.url or _read_mac_default("polar_server_url")
    api_key = args.api_key or _read_mac_default("polar_api_key")
    if not url or not api_key:
        print("Error: --url and --api-key are required (could not read from macOS Polar defaults).", file=sys.stderr)
        return 1

    payload = export_remote(url, api_key)
    out_path = Path(args.output)
    out_path.write_text(json.dumps(payload, indent=2, ensure_ascii=False), encoding="utf-8")

    subs = sum(1 for p in payload["podcasts"] if p.get("subscribed"))
    bms = sum(len(j.get("bookmarks") or []) for j in payload["journal_entries"])
    print(
        f"Exported from {url} -> {out_path}:\n"
        f"  Podcasts:          {len(payload['podcasts'])} ({subs} subscribed)\n"
        f"  Journal entries:   {len(payload['journal_entries'])} ({bms} bookmarks)\n"
        f"  Episode progress:  {len(payload['episode_progress'])}\n"
        f"  Queue items:       {len(payload['queue_items'])}\n"
        f"  Playlists:         {len(payload['playlists'])}\n"
        f"  Dismissed inbox:   {len(payload['dismissed_episodes'])}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
