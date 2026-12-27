#!/usr/bin/env python3
"""
One-time Polar SQLite -> Polar CloudKit v2 JSON backup exporter.

Reads a Polar SQLite database (default: data/polar.db) and produces a self-contained
`polar-export.json` file that can be imported directly in Polar (iOS / macOS) under
Settings -> Backup & Migration -> Import Backup (JSON).

Usage:
    python3 scripts/export_sqlite_to_polar_json.py --db data/polar.db -o polar-export.json
"""

import argparse
import json
import sqlite3
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, List, Optional


def _iso(val: Any) -> Optional[str]:
    if val is None:
        return None
    s = str(val).strip()
    if not s:
        return None
    if " " in s and "T" not in s:
        s = s.replace(" ", "T", 1)
    if not (s.endswith("Z") or "+" in s[10:] or "-" in s[10:]):
        s += "Z"
    return s


def _table_exists(conn: sqlite3.Connection, table: str) -> bool:
    row = conn.execute(
        "SELECT 1 FROM sqlite_master WHERE type='table' AND name=?", (table,)
    ).fetchone()
    return row is not None


def _table_cols(conn: sqlite3.Connection, table: str) -> set:
    return {r[1] for r in conn.execute(f"PRAGMA table_info({table})").fetchall()}


def export_sqlite(db_path: Path) -> Dict[str, Any]:
    if not db_path.exists():
        raise FileNotFoundError(f"SQLite database not found: {db_path}")

    conn = sqlite3.connect(str(db_path))
    conn.row_factory = sqlite3.Row

    try:
        # 1. Subscriptions lookup
        subs_by_pid: Dict[int, sqlite3.Row] = {}
        if _table_exists(conn, "subscriptions"):
            for r in conn.execute("SELECT * FROM subscriptions").fetchall():
                subs_by_pid[int(r["podcast_id"])] = r

        # Listened count per podcast
        listened_counts: Dict[int, int] = {}
        if _table_exists(conn, "play_history"):
            ph_cols = _table_cols(conn, "play_history")
            if "completion_type" in ph_cols:
                rows = conn.execute(
                    """
                    SELECT podcast_id, COUNT(*) AS cnt
                    FROM play_history
                    WHERE COALESCE(is_skipped, 0) = 0 AND COALESCE(completion_type, 'finished') != 'skipped'
                    GROUP BY podcast_id
                    """
                ).fetchall()
            else:
                rows = conn.execute(
                    "SELECT podcast_id, COUNT(*) AS cnt FROM play_history WHERE COALESCE(is_skipped, 0) = 0 GROUP BY podcast_id"
                ).fetchall()
            for r in rows:
                if r["podcast_id"] is not None:
                    listened_counts[int(r["podcast_id"])] = int(r["cnt"])

        # 2. Podcasts
        podcasts: List[Dict[str, Any]] = []
        podcasts_by_id: Dict[int, Dict[str, Any]] = {}
        if _table_exists(conn, "podcasts"):
            pod_cols = _table_cols(conn, "podcasts")
            for r in conn.execute("SELECT * FROM podcasts ORDER BY id ASC").fetchall():
                pid = int(r["id"])
                sub = subs_by_pid.get(pid)
                legacy_sub = bool(r["subscribed"]) if "subscribed" in pod_cols else False
                is_subscribed = (sub is not None) if subs_by_pid else legacy_sub
                sync_order = (
                    (sub["sync_order"] if sub is not None else None)
                    or (r["sync_order"] if "sync_order" in pod_cols else None)
                    or "oldest_first"
                )
                sync_limit = (
                    (sub["sync_limit"] if sub is not None else None)
                    or (r["sync_limit"] if "sync_limit" in pod_cols else None)
                    or 5
                )
                sync_start = (
                    (sub["sync_start_after_guid"] if sub is not None else None)
                    or (r["sync_start_after_guid"] if "sync_start_after_guid" in pod_cols else None)
                )
                pod_obj = {
                    "id": pid,
                    "title": r["title"] or "Untitled Podcast",
                    "feed_url": r["feed_url"] or "",
                    "artwork_url": r["artwork_url"] if "artwork_url" in pod_cols else None,
                    "itunes_id": r["itunes_id"] if "itunes_id" in pod_cols else None,
                    "website_url": r["website_url"] if "website_url" in pod_cols else None,
                    "subscribed": is_subscribed,
                    "sync_order": sync_order,
                    "sync_limit": int(sync_limit),
                    "sync_start_after_guid": sync_start,
                    "created_at": _iso(r["created_at"]) if "created_at" in pod_cols else None,
                    "listened_count": listened_counts.get(pid, 0),
                }
                podcasts.append(pod_obj)
                podcasts_by_id[pid] = pod_obj

        # 3. Bookmarks grouped by journal_entry_id
        bookmarks_by_entry: Dict[int, List[Dict[str, Any]]] = {}
        if _table_exists(conn, "chapter_bookmarks"):
            for r in conn.execute("SELECT * FROM chapter_bookmarks ORDER BY timestamp_secs ASC").fetchall():
                jid = int(r["journal_entry_id"])
                bookmarks_by_entry.setdefault(jid, []).append({
                    "id": int(r["id"]),
                    "timestamp_secs": int(r["timestamp_secs"]),
                    "label": r["label"] or "",
                    "created_at": _iso(r["created_at"]),
                })

        # 4. Listening Journal / Play History
        journal_entries: List[Dict[str, Any]] = []
        if _table_exists(conn, "play_history"):
            ph_cols = _table_cols(conn, "play_history")
            for r in conn.execute("SELECT * FROM play_history ORDER BY played_at DESC").fetchall():
                jid = int(r["id"])
                pid = int(r["podcast_id"]) if r["podcast_id"] is not None else 0
                pod = podcasts_by_id.get(pid, {})
                is_skipped = bool(r["is_skipped"]) if "is_skipped" in ph_cols else False
                comp_type = (r["completion_type"] if "completion_type" in ph_cols else None) or (
                    "skipped" if is_skipped else "finished"
                )
                if is_skipped:
                    comp_type = "skipped"
                journal_entries.append({
                    "id": jid,
                    "podcast_id": pid,
                    "podcast_title": pod.get("title") or "Podcast",
                    "podcast_artwork_url": pod.get("artwork_url"),
                    "episode_guid": r["episode_guid"] or "",
                    "episode_title": r["episode_title"] or "Episode",
                    "completion_type": comp_type,
                    "is_skipped": is_skipped or comp_type == "skipped",
                    "episode_duration_secs": r["episode_duration_secs"] if "episode_duration_secs" in ph_cols else None,
                    "time_listened_secs": r["time_listened_secs"] if "time_listened_secs" in ph_cols else None,
                    "rating": r["rating"] if "rating" in ph_cols else None,
                    "personal_note": r["personal_note"] if "personal_note" in ph_cols else None,
                    "played_at": _iso(r["played_at"]),
                    "bookmarks": bookmarks_by_entry.get(jid, []),
                })

        # 5. Episode Progress
        episode_progress: List[Dict[str, Any]] = []
        if _table_exists(conn, "episode_progress"):
            for r in conn.execute("SELECT * FROM episode_progress WHERE progress_secs > 0").fetchall():
                episode_progress.append({
                    "podcast_id": int(r["podcast_id"]),
                    "episode_guid": r["episode_guid"] or "",
                    "progress_secs": float(r["progress_secs"] or 0),
                    "duration_secs": r["duration_secs"],
                    "updated_at": _iso(r["updated_at"]),
                })

        # 6. Queue Items
        queue_items: List[Dict[str, Any]] = []
        if _table_exists(conn, "queue_items"):
            for r in conn.execute("SELECT * FROM queue_items ORDER BY position ASC").fetchall():
                pid = int(r["podcast_id"]) if r["podcast_id"] is not None else 0
                pod = podcasts_by_id.get(pid, {})
                queue_items.append({
                    "id": int(r["id"]),
                    "podcast_id": pid,
                    "podcast_title": pod.get("title") or "Podcast",
                    "podcast_artwork_url": pod.get("artwork_url"),
                    "episode_guid": r["episode_guid"] or "",
                    "episode_title": r["episode_title"] or "Episode",
                    "enclosure_url": r["enclosure_url"],
                    "duration_secs": r["duration_secs"],
                    "position": int(r["position"] or 0),
                    "progress_secs": int(r["progress_secs"] or 0),
                    "added_at": _iso(r["added_at"]),
                })

        # 7. Playlists + Playlist Episodes
        playlists: List[Dict[str, Any]] = []
        if _table_exists(conn, "playlists"):
            pl_eps_by_id: Dict[int, List[Dict[str, Any]]] = {}
            if _table_exists(conn, "playlist_episodes"):
                for er in conn.execute("SELECT * FROM playlist_episodes ORDER BY position ASC").fetchall():
                    pl_eps_by_id.setdefault(int(er["playlist_id"]), []).append({
                        "episode_guid": er["episode_guid"] or "",
                        "episode_title": er["episode_title"] or "Episode",
                        "podcast_id": er["podcast_id"],
                        "podcast_title": er["podcast_title"] or "Podcast",
                        "podcast_artwork_url": er["podcast_artwork_url"],
                        "enclosure_url": er["enclosure_url"],
                        "duration_secs": er["duration_secs"],
                        "position": int(er["position"] or 0),
                        "is_completed": bool(er["is_completed"]),
                        "added_at": _iso(er["added_at"]),
                    })

            for r in conn.execute("SELECT * FROM playlists ORDER BY updated_at DESC").fetchall():
                pl_id = int(r["id"])
                playlists.append({
                    "uuid": r["uuid"],
                    "title": r["title"] or "Playlist",
                    "description": r["description"],
                    "is_smart": bool(r["is_smart"]),
                    "smart_rules": r["smart_rules"],
                    "auto_remove_finished": bool(r["auto_remove_finished"]),
                    "last_played_episode_guid": r["last_played_episode_guid"],
                    "last_played_position_secs": float(r["last_played_position_secs"] or 0),
                    "created_at": _iso(r["created_at"]),
                    "updated_at": _iso(r["updated_at"]),
                    "episodes": pl_eps_by_id.get(pl_id, []),
                })

        # 8. Dismissed Inbox Episodes
        dismissed_episodes: List[Dict[str, Any]] = []
        if _table_exists(conn, "new_episodes"):
            for r in conn.execute(
                "SELECT podcast_id, episode_guid, discovered_at FROM new_episodes WHERE is_dismissed = 1"
            ).fetchall():
                dismissed_episodes.append({
                    "podcast_id": int(r["podcast_id"]) if r["podcast_id"] is not None else 0,
                    "episode_guid": r["episode_guid"] or "",
                    "dismissed_at": _iso(r["discovered_at"]),
                })

        return {
            "format": "polar-backup",
            "version": 1,
            "exported_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "podcasts": podcasts,
            "journal_entries": journal_entries,
            "episode_progress": episode_progress,
            "queue_items": queue_items,
            "playlists": playlists,
            "dismissed_episodes": dismissed_episodes,
        }
    finally:
        conn.close()


def main() -> int:
    parser = argparse.ArgumentParser(description="Export Polar SQLite database to polar-export.json")
    parser.add_argument("--db", default="data/polar.db", help="Path to SQLite database (default: data/polar.db)")
    parser.add_argument("-o", "--output", default="polar-export.json", help="Output JSON file path")
    args = parser.parse_args()

    payload = export_sqlite(Path(args.db))
    out_path = Path(args.output)
    out_path.write_text(json.dumps(payload, indent=2, ensure_ascii=False), encoding="utf-8")

    print(
        f"Exported to {out_path}:\n"
        f"  Podcasts:          {len(payload['podcasts'])} "
        f"({sum(1 for p in payload['podcasts'] if p['subscribed'])} subscribed)\n"
        f"  Journal entries:   {len(payload['journal_entries'])}\n"
        f"  Episode progress:  {len(payload['episode_progress'])}\n"
        f"  Queue items:       {len(payload['queue_items'])}\n"
        f"  Playlists:         {len(payload['playlists'])}\n"
        f"  Dismissed inbox:   {len(payload['dismissed_episodes'])}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
