from fastapi import APIRouter, Depends, Query
from sqlalchemy.orm import Session
from sqlalchemy import or_, desc
from typing import Optional
from datetime import datetime

from ...database import get_db
from ...models import DeviceSync, EpisodeProgress, PlayHistory, Podcast, Subscription, QueueItem
from ...schemas import (
    DeviceRegisterRequest,
    EpisodeProgressResponse,
    PodcastResponse,
    SyncPullResponse,
    SyncPushRequest,
)
from ...services.sync_service import handle_episode_listened
from .journal import _format_entry
from .progress import upsert_episode_progress, _normalize_dt
from .queue import _format_queue_item, _progress_lookup_map, prune_finished_queue_items

router = APIRouter(prefix="/sync", tags=["API Sync"])


def _format_sync_podcast(p: Podcast, db: Session) -> PodcastResponse:
    l_cnt = db.query(PlayHistory).filter(
        PlayHistory.podcast_id == p.id,
        PlayHistory.is_skipped == False,
    ).count()
    return PodcastResponse(
        id=p.id,
        title=p.title,
        feed_url=p.feed_url,
        artwork_url=p.artwork_url,
        itunes_id=p.itunes_id,
        website_url=p.website_url,
        subscribed=p.subscribed,
        sync_order=p.sync_order,
        sync_limit=p.sync_limit,
        sync_start_after_guid=p.sync_start_after_guid,
        created_at=p.created_at,
        listened_count=l_cnt,
    )


@router.post("/register")
def register_device(payload: DeviceRegisterRequest, db: Session = Depends(get_db)):
    """Register or heartbeat an iOS device for cloud synchronization."""
    device = db.query(DeviceSync).filter(DeviceSync.device_id == payload.device_id).first()
    now = datetime.utcnow()
    if not device:
        device = DeviceSync(
            device_id=payload.device_id,
            device_name=payload.device_name or "iPhone",
            last_sync_at=now,
            sync_token=now.isoformat(),
        )
        db.add(device)
    else:
        if payload.device_name:
            device.device_name = payload.device_name
        device.last_sync_at = now
    db.commit()
    db.refresh(device)

    return {
        "status": "ok",
        "device_id": device.device_id,
        "sync_token": device.sync_token,
        "last_sync_at": device.last_sync_at.isoformat(),
    }


@router.post("/push")
def sync_push(payload: SyncPushRequest, db: Session = Depends(get_db)):
    """Push local journal entries, episode progress, and queue updates from iOS device to cloud."""
    # Update device heartbeat safely
    try:
        dev = db.query(DeviceSync).filter(DeviceSync.device_id == payload.device_id).first()
        if dev:
            dev.last_sync_at = datetime.utcnow()
        else:
            dev = DeviceSync(
                device_id=payload.device_id,
                device_name="iOS Device",
                last_sync_at=datetime.utcnow(),
            )
            db.add(dev)
        db.commit()
    except Exception as e:
        db.rollback()
        from ...core.logger import log_system_event
        log_system_event("WARNING", "Sync", f"Device heartbeat warning: {e}")

    # 1. Process journal entries first (removes finished/skipped from Queue, Inbox, and EpisodeProgress)
    synced_journal = 0
    for entry in payload.journal_entries:
        podcast = db.query(Podcast).filter(Podcast.id == entry.podcast_id).first()
        if not podcast:
            continue

        handle_episode_listened(
            podcast=podcast,
            episode_guid=entry.episode_guid,
            episode_title=entry.episode_title,
            completion_type=entry.completion_type or "finished",
            episode_duration_secs=entry.episode_duration_secs,
            time_listened_secs=entry.time_listened_secs,
            rating=entry.rating,
            personal_note=entry.personal_note,
            db=db,
        )

        # Set specific played_at if provided
        if entry.played_at:
            rec = db.query(PlayHistory).filter(
                PlayHistory.podcast_id == podcast.id,
                PlayHistory.episode_guid == entry.episode_guid.strip(),
            ).first()
            if rec:
                rec.played_at = _normalize_dt(entry.played_at)
                db.commit()
        synced_journal += 1

    # Collect current history map for conflict checks
    history_rows = db.query(PlayHistory.podcast_id, PlayHistory.episode_guid, PlayHistory.played_at).all()
    history_played_at = {
        (row[0], str(row[1]).strip()): _normalize_dt(row[2])
        for row in history_rows
        if row[1]
    }
    valid_podcast_ids = {row[0] for row in db.query(Podcast.id).all()}

    # 2. Process unified episode progress updates
    synced_progress = 0
    if payload.episode_progress:
        for prog in payload.episode_progress:
            if prog.podcast_id not in valid_podcast_ids:
                continue
            clean_guid = prog.episode_guid.strip()
            if not clean_guid:
                continue
            pair = (prog.podcast_id, clean_guid)
            incoming_dt = _normalize_dt(prog.updated_at)

            # Skip stale progress for episodes already finished/skipped
            if pair in history_played_at and incoming_dt <= history_played_at[pair]:
                continue

            if prog.progress_secs <= 0:
                db.query(EpisodeProgress).filter(
                    EpisodeProgress.podcast_id == prog.podcast_id,
                    EpisodeProgress.episode_guid == clean_guid,
                ).delete()
            else:
                upsert_episode_progress(
                    db=db,
                    podcast_id=prog.podcast_id,
                    episode_guid=clean_guid,
                    progress_secs=prog.progress_secs,
                    duration_secs=prog.duration_secs,
                    updated_at=incoming_dt,
                )
            synced_progress += 1
        db.commit()

    # 3. Replace queue if sent (handles explicit empty list [] too, and never resurrects finished episodes)
    if payload.queue_items is not None:
        progress_map = _progress_lookup_map(db)
        db.query(QueueItem).delete()
        seen_pairs = set()
        pos = 0
        for q in payload.queue_items:
            if q.podcast_id not in valid_podcast_ids:
                continue
            clean_guid = q.episode_guid.strip()
            pair = (q.podcast_id, clean_guid)
            if not clean_guid or pair in history_played_at or pair in seen_pairs:
                continue
            seen_pairs.add(pair)
            unified_prog = progress_map.get(pair, q.progress_secs or 0)
            item = QueueItem(
                podcast_id=q.podcast_id,
                episode_guid=clean_guid,
                episode_title=q.episode_title.strip(),
                enclosure_url=q.enclosure_url,
                duration_secs=q.duration_secs,
                position=pos,
                progress_secs=unified_prog,
            )
            db.add(item)
            pos += 1
        db.commit()

    return {
        "status": "ok",
        "synced_journal_entries": synced_journal,
        "synced_progress_entries": synced_progress,
        "new_sync_token": datetime.utcnow().isoformat(),
    }


@router.get("/pull", response_model=SyncPullResponse)
def sync_pull(
    since: Optional[str] = None,
    limit: Optional[int] = Query(None, description="Max entries to return; defaults to all for full sync or 200 for incremental"),
    db: Session = Depends(get_db),
):
    """Pull incremental journal entries, subscriptions, referenced unsubscribed podcasts, active queue, and episode progress."""
    now_token = datetime.utcnow().isoformat()

    # 1. Fetch journal entries
    journal_query = db.query(PlayHistory).join(Podcast, PlayHistory.podcast_id == Podcast.id)
    if since:
        try:
            since_dt = datetime.fromisoformat(since)
            journal_query = journal_query.filter(
                or_(
                    PlayHistory.played_at >= since_dt,
                    PlayHistory.updated_at >= since_dt,
                    PlayHistory.created_at >= since_dt,
                )
            )
        except ValueError:
            pass

    journal_query = journal_query.order_by(desc(PlayHistory.played_at))
    if limit is not None:
        entries = journal_query.limit(limit).all()
    elif since:
        entries = journal_query.limit(200).all()
    else:
        entries = journal_query.all()

    formatted_entries = [_format_entry(e) for e in entries]

    # 2. Fetch subscriptions
    podcasts = (
        db.query(Podcast)
        .join(Subscription, Subscription.podcast_id == Podcast.id)
        .order_by(Podcast.title.asc())
        .all()
    )
    sub_ids = {p.id for p in podcasts}
    formatted_subs = [_format_sync_podcast(p, db) for p in podcasts]

    # 3. Fetch pruned queue with unified progress
    prune_finished_queue_items(db)
    progress_map = _progress_lookup_map(db)
    queue_items = db.query(QueueItem).join(Podcast, QueueItem.podcast_id == Podcast.id).order_by(QueueItem.position.asc()).all()
    formatted_queue = [_format_queue_item(q, progress_map) for q in queue_items]

    # 4. Fetch active unified episode progress (excluding finished/skipped)
    finished_pairs = {
        (row[0], str(row[1]).strip())
        for row in db.query(PlayHistory.podcast_id, PlayHistory.episode_guid).all()
        if row[1]
    }
    progress_rows = (
        db.query(EpisodeProgress)
        .filter(EpisodeProgress.progress_secs > 0)
        .order_by(desc(EpisodeProgress.updated_at))
        .all()
    )
    active_progress = [
        EpisodeProgressResponse.model_validate(pr)
        for pr in progress_rows
        if (pr.podcast_id, str(pr.episode_guid).strip()) not in finished_pairs
    ]

    # 5. Fetch referenced unsubscribed podcasts so iOS can open PodcastDetailView from Queue/Journal/Progress
    referenced_ids = set()
    for q in queue_items:
        if q.podcast_id not in sub_ids:
            referenced_ids.add(q.podcast_id)
    for pr in active_progress:
        if pr.podcast_id not in sub_ids:
            referenced_ids.add(pr.podcast_id)
    for e in entries:
        if e.podcast_id not in sub_ids:
            referenced_ids.add(e.podcast_id)

    formatted_referenced = []
    if referenced_ids:
        ref_pods = db.query(Podcast).filter(Podcast.id.in_(referenced_ids)).order_by(Podcast.title.asc()).all()
        formatted_referenced = [_format_sync_podcast(p, db) for p in ref_pods]

    return SyncPullResponse(
        sync_token=now_token,
        journal_entries=formatted_entries,
        subscriptions=formatted_subs,
        referenced_podcasts=formatted_referenced,
        queue_items=formatted_queue,
        episode_progress=active_progress,
    )


@router.get("/export")
def export_polar_backup(db: Session = Depends(get_db)):
    """Export full Polar database (subscriptions, journal, bookmarks, progress, queue, playlists, dismissed inbox)
    into the portable `polar-backup` v1 JSON format for CloudKit v2 migration."""
    from ...models import Playlist, NewEpisode

    def _iso(dt: Optional[datetime]) -> Optional[str]:
        if dt is None:
            return None
        s = dt.isoformat()
        if not (s.endswith("Z") or "+" in s[10:] or "-" in s[10:]):
            s += "Z"
        return s

    all_pods = db.query(Podcast).order_by(Podcast.id.asc()).all()
    pods_by_id = {p.id: p for p in all_pods}

    podcasts_payload = []
    for p in all_pods:
        listened = (
            db.query(PlayHistory)
            .filter(
                PlayHistory.podcast_id == p.id,
                PlayHistory.is_skipped == False,
                PlayHistory.completion_type != "skipped",
            )
            .count()
        )
        podcasts_payload.append({
            "id": p.id,
            "title": p.title or "Untitled Podcast",
            "feed_url": p.feed_url or "",
            "artwork_url": p.artwork_url,
            "itunes_id": p.itunes_id,
            "website_url": p.website_url,
            "subscribed": bool(p.subscribed),
            "sync_order": p.sync_order,
            "sync_limit": p.sync_limit,
            "sync_start_after_guid": p.sync_start_after_guid,
            "created_at": _iso(p.created_at),
            "listened_count": listened,
        })

    entries = db.query(PlayHistory).order_by(desc(PlayHistory.played_at)).all()
    journal_payload = []
    for e in entries:
        pod = pods_by_id.get(e.podcast_id)
        is_skip = bool(e.is_skipped or e.completion_type == "skipped")
        journal_payload.append({
            "id": e.id,
            "podcast_id": e.podcast_id or 0,
            "podcast_title": pod.title if pod else "Podcast",
            "podcast_artwork_url": pod.artwork_url if pod else None,
            "episode_guid": e.episode_guid or "",
            "episode_title": e.episode_title or "Episode",
            "completion_type": "skipped" if is_skip else (e.completion_type or "finished"),
            "is_skipped": is_skip,
            "episode_duration_secs": e.episode_duration_secs,
            "time_listened_secs": e.time_listened_secs,
            "rating": e.rating,
            "personal_note": e.personal_note,
            "played_at": _iso(e.played_at),
            "bookmarks": [
                {
                    "id": b.id,
                    "timestamp_secs": b.timestamp_secs,
                    "label": b.label,
                    "created_at": _iso(b.created_at),
                }
                for b in sorted(e.bookmarks or [], key=lambda x: x.timestamp_secs)
            ],
        })

    progress_rows = db.query(EpisodeProgress).filter(EpisodeProgress.progress_secs > 0).all()
    progress_payload = [
        {
            "podcast_id": pr.podcast_id,
            "episode_guid": pr.episode_guid,
            "progress_secs": float(pr.progress_secs),
            "duration_secs": pr.duration_secs,
            "updated_at": _iso(pr.updated_at),
        }
        for pr in progress_rows
    ]

    queue_rows = db.query(QueueItem).order_by(QueueItem.position.asc()).all()
    queue_payload = []
    for q in queue_rows:
        pod = pods_by_id.get(q.podcast_id)
        queue_payload.append({
            "id": q.id,
            "podcast_id": q.podcast_id or 0,
            "podcast_title": pod.title if pod else "Podcast",
            "podcast_artwork_url": pod.artwork_url if pod else None,
            "episode_guid": q.episode_guid,
            "episode_title": q.episode_title,
            "enclosure_url": q.enclosure_url,
            "duration_secs": q.duration_secs,
            "position": q.position,
            "progress_secs": q.progress_secs,
            "added_at": _iso(q.added_at),
        })

    pl_rows = db.query(Playlist).order_by(desc(Playlist.updated_at)).all()
    playlists_payload = [
        {
            "uuid": pl.uuid,
            "title": pl.title,
            "description": pl.description,
            "is_smart": bool(pl.is_smart),
            "smart_rules": pl.smart_rules,
            "auto_remove_finished": bool(pl.auto_remove_finished),
            "last_played_episode_guid": pl.last_played_episode_guid,
            "last_played_position_secs": float(pl.last_played_position_secs or 0),
            "created_at": _iso(pl.created_at),
            "updated_at": _iso(pl.updated_at),
            "episodes": [
                {
                    "episode_guid": pe.episode_guid,
                    "episode_title": pe.episode_title,
                    "podcast_id": pe.podcast_id,
                    "podcast_title": pe.podcast_title,
                    "podcast_artwork_url": pe.podcast_artwork_url,
                    "enclosure_url": pe.enclosure_url,
                    "duration_secs": pe.duration_secs,
                    "position": pe.position,
                    "is_completed": bool(pe.is_completed),
                    "added_at": _iso(pe.added_at),
                }
                for pe in sorted(pl.episodes or [], key=lambda x: x.position)
            ],
        }
        for pl in pl_rows
    ]

    dismissed_rows = db.query(NewEpisode).filter(NewEpisode.is_dismissed == True).all()
    dismissed_payload = [
        {
            "podcast_id": ne.podcast_id or 0,
            "episode_guid": ne.episode_guid,
            "dismissed_at": _iso(ne.discovered_at),
        }
        for ne in dismissed_rows
    ]

    return {
        "format": "polar-backup",
        "version": 1,
        "exported_at": _iso(datetime.utcnow()),
        "podcasts": podcasts_payload,
        "journal_entries": journal_payload,
        "episode_progress": progress_payload,
        "queue_items": queue_payload,
        "playlists": playlists_payload,
        "dismissed_episodes": dismissed_payload,
    }
