from fastapi import APIRouter, Depends, HTTPException, BackgroundTasks
from sqlalchemy.orm import Session
from typing import List, Optional
from datetime import datetime

from ...database import get_db
from ...models import Podcast, Subscription, PlayHistory, QueueItem, NewEpisode, EpisodeProgress
from ...schemas import (
    PodcastResponse,
    PodcastCreate,
    PodcastUpdate,
    PodcastEnsureRequest,
    PodcastBrowseRequest,
    PodcastBrowseResponse,
    EpisodeResponse,
    EpisodeSkipRequest,
)
from ...services.feed_parser import (
    fetch_feed_episodes,
    fetch_feed_episodes_with_meta,
    clear_proxy_cache,
)
from ...services.sync_service import poll_podcast_for_new_episodes
from ...services.subscription_service import find_podcast, subscribe_podcast, unsubscribe_podcast

router = APIRouter(prefix="/podcasts", tags=["API Podcasts"])


def _format_podcast_response(p: Podcast, listened_count: int) -> PodcastResponse:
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
        listened_count=listened_count,
    )


def _find_podcast_by_feed_url(db: Session, feed_url: str, itunes_id: Optional[str] = None) -> Optional[Podcast]:
    return find_podcast(db, feed_url=feed_url, itunes_id=itunes_id)


def _build_episode_responses(
    feed_episodes: List[dict],
    podcast_id: Optional[int],
    db: Session,
) -> List[EpisodeResponse]:
    history_by_guid = {}
    queue_guids = set()
    progress_by_guid = {}

    if podcast_id is not None:
        history_records = db.query(PlayHistory).filter(PlayHistory.podcast_id == podcast_id).all()
        history_by_guid = {h.episode_guid: h for h in history_records if h.episode_guid}

        queue_guids = {
            row[0]
            for row in db.query(QueueItem.episode_guid).filter(QueueItem.podcast_id == podcast_id).all()
            if row[0]
        }

        progress_records = db.query(EpisodeProgress).filter(EpisodeProgress.podcast_id == podcast_id).all()
        progress_by_guid = {pr.episode_guid: pr for pr in progress_records if pr.episode_guid}

    results = []
    for ep in feed_episodes:
        guid = ep["guid"]
        h = history_by_guid.get(guid)
        pr = progress_by_guid.get(guid)
        is_played = h is not None and not h.is_skipped
        is_skipped = h is not None and h.is_skipped
        results.append(
            EpisodeResponse(
                guid=guid,
                title=ep.get("title", "Untitled Episode"),
                description=ep.get("description", ""),
                pub_date=ep.get("pub_date"),
                link=ep.get("link", ""),
                enclosure_url=ep.get("enclosure_url", ""),
                duration_secs=ep.get("duration_secs"),
                played=is_played,
                skipped=is_skipped,
                completion_type=h.completion_type if h else None,
                played_at=h.played_at if h else None,
                rating=h.rating if h else None,
                is_queued=guid in queue_guids,
                progress_secs=0 if (is_played or is_skipped) else (pr.progress_secs if pr else 0),
                progress_updated_at=None if (is_played or is_skipped) else (pr.updated_at if pr else None),
            )
        )
    return results


@router.get("", response_model=List[PodcastResponse])
def list_podcasts(subscribed_only: bool = True, db: Session = Depends(get_db)):
    """List podcasts with play history counts. Defaults to active subscriptions only."""
    query = db.query(Podcast)
    if subscribed_only:
        query = query.join(Subscription, Subscription.podcast_id == Podcast.id)
    podcasts = query.order_by(Podcast.title.asc()).all()

    results = []
    for p in podcasts:
        listened_count = db.query(PlayHistory).filter(
            PlayHistory.podcast_id == p.id,
            PlayHistory.is_skipped == False,
        ).count()
        results.append(_format_podcast_response(p, listened_count))
    return results


@router.post("/browse", response_model=PodcastBrowseResponse)
def browse_podcast_by_feed_url(payload: PodcastBrowseRequest, db: Session = Depends(get_db)):
    """
    Read-only endpoint to inspect any podcast by RSS feed URL without creating a DB row.
    Cross-references existing history/queue/progress if a Podcast record already exists.
    """
    clean_url = payload.feed_url.strip()
    if not clean_url:
        raise HTTPException(status_code=400, detail="feed_url is required")

    feed_episodes, artwork_url, feed_meta = fetch_feed_episodes_with_meta(clean_url)
    existing = _find_podcast_by_feed_url(db, clean_url)

    podcast_id = existing.id if existing else None
    listened_count = 0
    if existing:
        listened_count = db.query(PlayHistory).filter(
            PlayHistory.podcast_id == existing.id,
            PlayHistory.is_skipped == False,
        ).count()

    episodes = _build_episode_responses(feed_episodes, podcast_id, db)

    return PodcastBrowseResponse(
        podcast_id=podcast_id,
        title=(existing.title if existing and existing.title else feed_meta.get("title") or "Podcast"),
        feed_url=existing.feed_url if existing else clean_url,
        artwork_url=(existing.artwork_url if existing and existing.artwork_url else artwork_url),
        author=feed_meta.get("author") or None,
        description=feed_meta.get("description") or None,
        website_url=(existing.website_url if existing and existing.website_url else (feed_meta.get("website_url") or None)),
        itunes_id=existing.itunes_id if existing else None,
        subscribed=existing.subscribed if existing else False,
        sync_order=existing.sync_order if existing else "newest_first",
        listened_count=listened_count,
        episodes=episodes,
    )


@router.post("/ensure", response_model=PodcastResponse)
def ensure_podcast(payload: PodcastEnsureRequest, db: Session = Depends(get_db)):
    """
    Lazily ensure a Podcast DB row exists for an unsubscribed podcast interaction
    (play, queue, playlist, progress, journal) without subscribing to it.
    """
    clean_url = payload.feed_url.strip()
    if not clean_url:
        raise HTTPException(status_code=400, detail="feed_url is required")

    existing = _find_podcast_by_feed_url(db, clean_url, itunes_id=payload.itunes_id)
    if existing:
        changed = False
        if clean_url and existing.feed_url != clean_url:
            existing.feed_url = clean_url
            changed = True
        if payload.artwork_url and not existing.artwork_url:
            existing.artwork_url = payload.artwork_url
            changed = True
        if payload.website_url and not existing.website_url:
            existing.website_url = payload.website_url
            changed = True
        if payload.itunes_id and not existing.itunes_id:
            existing.itunes_id = payload.itunes_id
            changed = True
        if changed:
            db.commit()
            db.refresh(existing)
        listened_count = db.query(PlayHistory).filter(
            PlayHistory.podcast_id == existing.id,
            PlayHistory.is_skipped == False,
        ).count()
        return _format_podcast_response(existing, listened_count)

    title = payload.title
    artwork_url = payload.artwork_url
    website_url = payload.website_url

    if not title or not artwork_url or not website_url:
        _, feed_art, feed_meta = fetch_feed_episodes_with_meta(clean_url)
        if feed_art and not artwork_url:
            artwork_url = feed_art
        if feed_meta.get("title") and not title:
            title = feed_meta["title"]
        if feed_meta.get("website_url") and not website_url:
            website_url = feed_meta["website_url"]

    podcast = Podcast(
        title=(title or "Podcast").strip(),
        feed_url=clean_url,
        artwork_url=artwork_url,
        website_url=website_url,
        itunes_id=payload.itunes_id,
        created_at=datetime.utcnow(),
    )
    db.add(podcast)
    db.commit()
    db.refresh(podcast)
    return _format_podcast_response(podcast, 0)


@router.post("", response_model=PodcastResponse, status_code=201)
def create_podcast(
    payload: PodcastCreate,
    background_tasks: BackgroundTasks,
    db: Session = Depends(get_db),
):
    """Subscribe to a new podcast (or re-subscribe to an existing one, preserving history & stats)."""
    feed_url = payload.feed_url.strip()
    existing = _find_podcast_by_feed_url(db, feed_url, itunes_id=payload.itunes_id)
    if existing:
        was_subscribed = existing.subscribed
        changed = False
        if feed_url and existing.feed_url != feed_url:
            existing.feed_url = feed_url
            changed = True
        if payload.artwork_url and not existing.artwork_url:
            existing.artwork_url = payload.artwork_url
            changed = True
        if payload.website_url and not existing.website_url:
            existing.website_url = payload.website_url
            changed = True
        if payload.itunes_id and not existing.itunes_id:
            existing.itunes_id = payload.itunes_id
            changed = True
        if changed:
            db.commit()
            db.refresh(existing)

        if not was_subscribed:
            subscribe_podcast(
                db,
                existing,
                sync_order=payload.sync_order if "sync_order" in payload.model_fields_set else None,
                sync_limit=payload.sync_limit if "sync_limit" in payload.model_fields_set else None,
                sync_start_after_guid=payload.sync_start_after_guid if "sync_start_after_guid" in payload.model_fields_set else None,
            )
            background_tasks.add_task(poll_podcast_for_new_episodes, existing, db)

        listened_count = db.query(PlayHistory).filter(
            PlayHistory.podcast_id == existing.id,
            PlayHistory.is_skipped == False,
        ).count()
        return _format_podcast_response(existing, listened_count)

    title = payload.title
    artwork_url = payload.artwork_url
    website_url = payload.website_url

    # If title or artwork not provided, parse upstream RSS feed
    if not title or not artwork_url:
        _, feed_art, feed_meta = fetch_feed_episodes_with_meta(feed_url)
        if feed_art and not artwork_url:
            artwork_url = feed_art
        if feed_meta.get("website_url") and not website_url:
            website_url = feed_meta["website_url"]
        if not title:
            title = feed_meta.get("title") or "New Podcast"

    podcast = Podcast(
        title=title,
        feed_url=feed_url,
        artwork_url=artwork_url,
        website_url=website_url,
        itunes_id=payload.itunes_id,
        created_at=datetime.utcnow(),
    )
    db.add(podcast)
    db.commit()
    db.refresh(podcast)

    subscribe_podcast(
        db,
        podcast,
        sync_order=payload.sync_order if "sync_order" in payload.model_fields_set else None,
        sync_limit=payload.sync_limit if "sync_limit" in payload.model_fields_set else None,
        sync_start_after_guid=payload.sync_start_after_guid if "sync_start_after_guid" in payload.model_fields_set else None,
    )
    background_tasks.add_task(poll_podcast_for_new_episodes, podcast, db)

    return _format_podcast_response(podcast, 0)


@router.get("/{podcast_id}", response_model=PodcastResponse)
def get_podcast(podcast_id: int, db: Session = Depends(get_db)):
    """Get single podcast detail with stats."""
    podcast = db.query(Podcast).filter(Podcast.id == podcast_id).first()
    if not podcast:
        raise HTTPException(status_code=404, detail="Podcast not found")

    listened_count = db.query(PlayHistory).filter(
        PlayHistory.podcast_id == podcast.id,
        PlayHistory.is_skipped == False,
    ).count()

    return _format_podcast_response(podcast, listened_count)


@router.patch("/{podcast_id}", response_model=PodcastResponse)
def update_podcast(podcast_id: int, payload: PodcastUpdate, db: Session = Depends(get_db)):
    """Update podcast configuration and subscription status."""
    podcast = db.query(Podcast).filter(Podcast.id == podcast_id).first()
    if not podcast:
        raise HTTPException(status_code=404, detail="Podcast not found")

    if payload.title is not None:
        podcast.title = payload.title.strip()
    if payload.feed_url is not None:
        podcast.feed_url = payload.feed_url.strip()
    if payload.artwork_url is not None:
        podcast.artwork_url = payload.artwork_url.strip()

    if payload.subscribed is False:
        db.commit()
        unsubscribe_podcast(db, podcast)
    elif payload.subscribed is True:
        db.commit()
        subscribe_podcast(
            db,
            podcast,
            sync_order=payload.sync_order,
            sync_limit=payload.sync_limit,
            sync_start_after_guid=payload.sync_start_after_guid,
        )
    else:
        if podcast.subscription:
            if payload.sync_order is not None:
                podcast.subscription.sync_order = payload.sync_order
            if payload.sync_limit is not None:
                podcast.subscription.sync_limit = max(1, min(payload.sync_limit, 999))
            if payload.sync_start_after_guid is not None:
                podcast.subscription.sync_start_after_guid = payload.sync_start_after_guid.strip() or None
            podcast.subscription.updated_at = datetime.utcnow()
        db.commit()
        clear_proxy_cache(podcast.id)

    listened_count = db.query(PlayHistory).filter(
        PlayHistory.podcast_id == podcast.id,
        PlayHistory.is_skipped == False,
    ).count()

    return _format_podcast_response(podcast, listened_count)


@router.delete("/{podcast_id}")
def delete_podcast(podcast_id: int, hard: bool = False, db: Session = Depends(get_db)):
    """Remove a podcast's subscription and purge its inbox while preserving history & stats."""
    podcast = db.query(Podcast).filter(Podcast.id == podcast_id).first()
    if not podcast:
        raise HTTPException(status_code=404, detail="Podcast not found")

    unsubscribe_podcast(db, podcast)
    return {"status": "ok", "message": f"Removed '{podcast.title}' from subscriptions. History & stats preserved."}


@router.get("/{podcast_id}/episodes", response_model=List[EpisodeResponse])
def get_podcast_episodes(podcast_id: int, db: Session = Depends(get_db)):
    """Fetch feed episodes cross-referenced with PlayHistory, QueueItem, and EpisodeProgress."""
    podcast = db.query(Podcast).filter(Podcast.id == podcast_id).first()
    if not podcast:
        raise HTTPException(status_code=404, detail="Podcast not found")

    feed_episodes, artwork, feed_meta = fetch_feed_episodes_with_meta(podcast.feed_url)
    changed = False
    if artwork and not podcast.artwork_url:
        podcast.artwork_url = artwork
        changed = True
    if feed_meta.get("website_url") and not podcast.website_url:
        podcast.website_url = feed_meta["website_url"]
        changed = True
    if changed:
        db.commit()

    return _build_episode_responses(feed_episodes, podcast_id, db)


def _apply_episode_skip(
    podcast: Podcast,
    episode_guid: str,
    db: Session,
    target_skipped: Optional[bool] = None,
    episode_title: Optional[str] = None,
    episode_duration_secs: Optional[int] = None,
) -> dict:
    clean_guid = str(episode_guid).strip()
    if not clean_guid:
        raise HTTPException(status_code=400, detail="episode_guid is required")

    existing = db.query(PlayHistory).filter(
        PlayHistory.podcast_id == podcast.id,
        PlayHistory.episode_guid == clean_guid,
    ).first()

    should_skip = target_skipped if target_skipped is not None else not (existing is not None and existing.is_skipped)

    if not should_skip:
        if existing and existing.is_skipped:
            db.delete(existing)
            db.commit()
            clear_proxy_cache(podcast.id)
        return {"status": "ok", "skipped": False, "message": "Marked as unskipped"}

    now = datetime.utcnow()
    if existing:
        existing.is_skipped = True
        existing.completion_type = "skipped"
        existing.played_at = now
        existing.updated_at = now
        if episode_title and (not existing.episode_title or existing.episode_title.startswith("Episode ")):
            existing.episode_title = episode_title
        if episode_duration_secs is not None and existing.episode_duration_secs is None:
            existing.episode_duration_secs = episode_duration_secs
    else:
        db.add(PlayHistory(
            podcast_id=podcast.id,
            episode_guid=clean_guid,
            episode_title=episode_title,
            episode_duration_secs=episode_duration_secs,
            played_at=now,
            is_skipped=True,
            completion_type="skipped",
        ))

    db.query(QueueItem).filter(
        QueueItem.podcast_id == podcast.id,
        QueueItem.episode_guid == clean_guid,
    ).delete()
    db.query(NewEpisode).filter(
        NewEpisode.podcast_id == podcast.id,
        NewEpisode.episode_guid == clean_guid,
    ).update({"is_dismissed": True, "is_queued": False}, synchronize_session=False)
    db.query(EpisodeProgress).filter(
        EpisodeProgress.podcast_id == podcast.id,
        EpisodeProgress.episode_guid == clean_guid,
    ).delete()
    db.commit()
    clear_proxy_cache(podcast.id)
    return {"status": "ok", "skipped": True, "message": "Marked as skipped"}


@router.post("/{podcast_id}/episodes/skip")
def set_episode_skip(podcast_id: int, payload: EpisodeSkipRequest, db: Session = Depends(get_db)):
    """Set or toggle skip state for an episode using a JSON body (safe for URL GUIDs behind reverse proxies)."""
    podcast = db.query(Podcast).filter(Podcast.id == podcast_id).first()
    if not podcast:
        raise HTTPException(status_code=404, detail="Podcast not found")

    return _apply_episode_skip(
        podcast=podcast,
        episode_guid=payload.episode_guid,
        db=db,
        target_skipped=payload.skipped,
        episode_title=payload.episode_title,
        episode_duration_secs=payload.episode_duration_secs,
    )


@router.post("/{podcast_id}/episodes/{episode_guid:path}/toggle-skip")
def toggle_episode_skip(podcast_id: int, episode_guid: str, db: Session = Depends(get_db)):
    """Legacy path-based toggle skip route kept for backward compatibility."""
    podcast = db.query(Podcast).filter(Podcast.id == podcast_id).first()
    if not podcast:
        raise HTTPException(status_code=404, detail="Podcast not found")

    return _apply_episode_skip(podcast=podcast, episode_guid=episode_guid, db=db)
