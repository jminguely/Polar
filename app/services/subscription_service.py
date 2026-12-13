from datetime import datetime
from typing import Optional, Tuple
from sqlalchemy.orm import Session

from ..models import Podcast, Subscription, NewEpisode, AppSetting
from .feed_parser import clear_proxy_cache


def get_default_sync_settings(db: Session) -> Tuple[str, int]:
    """Return (default_sync_order, default_sync_limit) from AppSetting."""
    sync_order_setting = db.query(AppSetting).filter(AppSetting.key == "default_sync_order").first()
    sync_limit_setting = db.query(AppSetting).filter(AppSetting.key == "default_sync_limit").first()

    default_sync_order = sync_order_setting.value if sync_order_setting else "oldest_first"
    try:
        default_sync_limit = int(sync_limit_setting.value) if sync_limit_setting else 5
    except (TypeError, ValueError):
        default_sync_limit = 5
    return default_sync_order, default_sync_limit


def find_podcast(
    db: Session,
    feed_url: Optional[str] = None,
    itunes_id: Optional[str] = None,
) -> Optional[Podcast]:
    """
    Find an existing Podcast by normalized feed_url (exact or trailing-slash variant),
    falling back to itunes_id if the feed URL has changed.
    """
    clean_url = (feed_url or "").strip()
    if clean_url:
        existing = db.query(Podcast).filter(Podcast.feed_url == clean_url).first()
        if existing:
            return existing
        stripped = clean_url.rstrip("/")
        alt = stripped if clean_url.endswith("/") else f"{stripped}/"
        existing = db.query(Podcast).filter(Podcast.feed_url == alt).first()
        if existing:
            return existing

    clean_itunes = str(itunes_id).strip() if itunes_id is not None else ""
    if clean_itunes:
        existing = db.query(Podcast).filter(Podcast.itunes_id == clean_itunes).first()
        if existing:
            return existing

    return None


def subscribe_podcast(
    db: Session,
    podcast: Podcast,
    sync_order: Optional[str] = None,
    sync_limit: Optional[int] = None,
    sync_start_after_guid: Optional[str] = None,
) -> Subscription:
    """
    Ensure an active Subscription exists for the given Podcast.
    If creating a new Subscription (including re-subscribing after removal),
    initializes with provided values or fresh app defaults.
    """
    sub = db.query(Subscription).filter(Subscription.podcast_id == podcast.id).first()
    now = datetime.utcnow()

    if sub:
        changed = False
        if sync_order is not None:
            sub.sync_order = sync_order
            changed = True
        if sync_limit is not None:
            sub.sync_limit = max(1, min(int(sync_limit), 999))
            changed = True
        if sync_start_after_guid is not None:
            sub.sync_start_after_guid = sync_start_after_guid.strip() or None
            changed = True
        if changed:
            sub.updated_at = now
            db.commit()
            db.refresh(sub)
            clear_proxy_cache(podcast.id)
        return sub

    default_order, default_limit = get_default_sync_settings(db)
    resolved_order = sync_order or default_order
    resolved_limit = max(1, min(int(sync_limit if sync_limit is not None else default_limit), 999))
    resolved_start_after = sync_start_after_guid.strip() if sync_start_after_guid else None

    sub = Subscription(
        podcast_id=podcast.id,
        sync_order=resolved_order,
        sync_limit=resolved_limit,
        sync_start_after_guid=resolved_start_after,
        subscribed_at=now,
        updated_at=now,
    )
    db.add(sub)
    db.commit()
    db.refresh(sub)
    db.refresh(podcast)
    clear_proxy_cache(podcast.id)
    return sub


def unsubscribe_podcast(db: Session, podcast: Podcast) -> bool:
    """
    Remove a podcast's active Subscription and purge its Inbox (NewEpisode) items,
    while preserving Podcast, PlayHistory, ChapterBookmark, EpisodeProgress,
    QueueItem, and PlaylistEpisode.
    Returns True if an active subscription was removed.
    """
    sub = db.query(Subscription).filter(Subscription.podcast_id == podcast.id).first()
    was_subscribed = sub is not None
    if sub:
        db.delete(sub)

    db.query(NewEpisode).filter(NewEpisode.podcast_id == podcast.id).delete()
    db.commit()
    db.refresh(podcast)
    clear_proxy_cache(podcast.id)
    return was_subscribed
