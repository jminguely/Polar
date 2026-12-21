from fastapi import APIRouter, Depends, HTTPException, BackgroundTasks
from sqlalchemy.orm import Session
from sqlalchemy import desc
from typing import List
from datetime import datetime

from ...database import get_db
from ...models import NewEpisode, Podcast, Subscription, QueueItem, EpisodeProgress, PlayHistory
from ...schemas import NewEpisodeResponse, QueueItemResponse
from ...services.feed_parser import clear_proxy_cache
from ...services.sync_service import check_all_podcasts_sync

router = APIRouter(prefix="/inbox", tags=["API Inbox"])

@router.get("", response_model=List[NewEpisodeResponse])
def get_inbox_episodes(limit: int = 50, db: Session = Depends(get_db)):
    """Get newly released unplayed episodes across all subscribed podcasts."""
    played_exists = (
        db.query(PlayHistory.id)
        .filter(
            PlayHistory.podcast_id == NewEpisode.podcast_id,
            PlayHistory.episode_guid == NewEpisode.episode_guid,
        )
        .exists()
    )
    items = (
        db.query(NewEpisode)
        .join(Podcast, NewEpisode.podcast_id == Podcast.id)
        .join(Subscription, Subscription.podcast_id == Podcast.id)
        .filter(NewEpisode.is_dismissed == False)
        .filter(~played_exists)
        .order_by(desc(NewEpisode.pub_date), desc(NewEpisode.discovered_at))
        .limit(limit)
        .all()
    )

    results = []
    for it in items:
        results.append(NewEpisodeResponse(
            id=it.id,
            podcast_id=it.podcast_id,
            podcast_title=it.podcast.title if it.podcast else None,
            podcast_artwork_url=it.podcast.artwork_url if it.podcast else None,
            episode_guid=it.episode_guid,
            title=it.title,
            description=it.description,
            enclosure_url=it.enclosure_url,
            duration_secs=it.duration_secs,
            pub_date=it.pub_date,
            is_dismissed=it.is_dismissed,
            is_queued=it.is_queued,
            discovered_at=it.discovered_at
        ))
    return results

@router.post("/{episode_id}/dismiss")
def dismiss_inbox_episode(episode_id: int, db: Session = Depends(get_db)):
    """Dismiss a new episode from the inbox."""
    episode = db.query(NewEpisode).filter(NewEpisode.id == episode_id).first()
    if not episode:
        raise HTTPException(status_code=404, detail="Episode not found in inbox")

    episode.is_dismissed = True
    db.commit()
    return {"status": "ok", "message": "Episode dismissed from inbox"}

@router.post("/{episode_id}/undismiss")
def undismiss_inbox_episode(episode_id: int, db: Session = Depends(get_db)):
    """Restore a dismissed episode back to the inbox (used for Undo)."""
    episode = db.query(NewEpisode).filter(NewEpisode.id == episode_id).first()
    if not episode:
        raise HTTPException(status_code=404, detail="Episode not found in inbox")

    episode.is_dismissed = False
    db.commit()
    return {"status": "ok", "message": "Episode restored to inbox"}

@router.post("/{episode_id}/skip")
def skip_inbox_episode(episode_id: int, db: Session = Depends(get_db)):
    """Mark a new inbox episode as skipped in history, purge from queue/progress, and dismiss from inbox."""
    episode = db.query(NewEpisode).filter(NewEpisode.id == episode_id).first()
    if not episode:
        raise HTTPException(status_code=404, detail="Episode not found in inbox")

    clean_guid = str(episode.episode_guid).strip()
    existing = db.query(PlayHistory).filter(
        PlayHistory.podcast_id == episode.podcast_id,
        PlayHistory.episode_guid == clean_guid,
    ).first()

    now = datetime.utcnow()
    if existing:
        existing.is_skipped = True
        existing.completion_type = "skipped"
        existing.played_at = now
        existing.updated_at = now
        if episode.title and not existing.episode_title:
            existing.episode_title = episode.title
        if episode.duration_secs and not existing.episode_duration_secs:
            existing.episode_duration_secs = episode.duration_secs
    else:
        db.add(PlayHistory(
            podcast_id=episode.podcast_id,
            episode_guid=clean_guid,
            episode_title=episode.title,
            episode_duration_secs=episode.duration_secs,
            played_at=now,
            is_skipped=True,
            completion_type="skipped",
        ))

    db.query(QueueItem).filter(
        QueueItem.podcast_id == episode.podcast_id,
        QueueItem.episode_guid == clean_guid,
    ).delete()
    db.query(EpisodeProgress).filter(
        EpisodeProgress.podcast_id == episode.podcast_id,
        EpisodeProgress.episode_guid == clean_guid,
    ).delete()

    # Dismiss this inbox item and any duplicate rows for the same (podcast_id, episode_guid)
    db.query(NewEpisode).filter(
        NewEpisode.podcast_id == episode.podcast_id,
        NewEpisode.episode_guid == clean_guid,
    ).update({"is_dismissed": True, "is_queued": False}, synchronize_session=False)
    episode.is_dismissed = True
    episode.is_queued = False
    db.commit()
    clear_proxy_cache(episode.podcast_id)
    return {"status": "ok", "skipped": True, "message": "Episode skipped"}

@router.post("/{episode_id}/unskip")
def unskip_inbox_episode(episode_id: int, db: Session = Depends(get_db)):
    """Undo skipping an inbox episode: remove skipped PlayHistory and restore to inbox."""
    episode = db.query(NewEpisode).filter(NewEpisode.id == episode_id).first()
    if not episode:
        raise HTTPException(status_code=404, detail="Episode not found in inbox")

    clean_guid = str(episode.episode_guid).strip()
    existing = db.query(PlayHistory).filter(
        PlayHistory.podcast_id == episode.podcast_id,
        PlayHistory.episode_guid == clean_guid,
        PlayHistory.is_skipped == True,
    ).first()
    if existing:
        db.delete(existing)

    episode.is_dismissed = False
    db.commit()
    clear_proxy_cache(episode.podcast_id)
    return {"status": "ok", "skipped": False, "message": "Episode restored to inbox"}

@router.post("/{episode_id}/queue", response_model=QueueItemResponse)
def queue_inbox_episode(episode_id: int, db: Session = Depends(get_db)):
    """Add a new inbox episode directly into the playback queue and dismiss it from inbox."""
    episode = db.query(NewEpisode).filter(NewEpisode.id == episode_id).first()
    if not episode:
        raise HTTPException(status_code=404, detail="Episode not found in inbox")

    # Check if already queued
    existing_queue = db.query(QueueItem).filter(
        QueueItem.podcast_id == episode.podcast_id,
        QueueItem.episode_guid == episode.episode_guid
    ).first()

    if existing_queue:
        episode.is_queued = True
        episode.is_dismissed = True
        db.commit()
        return QueueItemResponse(
            id=existing_queue.id,
            podcast_id=existing_queue.podcast_id,
            podcast_title=episode.podcast.title if episode.podcast else None,
            podcast_artwork_url=episode.podcast.artwork_url if episode.podcast else None,
            episode_guid=existing_queue.episode_guid,
            episode_title=existing_queue.episode_title,
            enclosure_url=existing_queue.enclosure_url,
            duration_secs=existing_queue.duration_secs,
            position=existing_queue.position,
            progress_secs=existing_queue.progress_secs,
            added_at=existing_queue.added_at
        )

    # Determine next position and unified progress
    last_item = db.query(QueueItem).order_by(desc(QueueItem.position)).first()
    next_pos = (last_item.position + 1) if last_item else 0
    ep_prog = db.query(EpisodeProgress).filter(
        EpisodeProgress.podcast_id == episode.podcast_id,
        EpisodeProgress.episode_guid == episode.episode_guid
    ).first()

    queue_item = QueueItem(
        podcast_id=episode.podcast_id,
        episode_guid=episode.episode_guid,
        episode_title=episode.title,
        enclosure_url=episode.enclosure_url,
        duration_secs=episode.duration_secs,
        position=next_pos,
        progress_secs=ep_prog.progress_secs if ep_prog else 0
    )
    db.add(queue_item)
    episode.is_queued = True
    episode.is_dismissed = True
    db.commit()
    db.refresh(queue_item)

    return QueueItemResponse(
        id=queue_item.id,
        podcast_id=queue_item.podcast_id,
        podcast_title=episode.podcast.title if episode.podcast else None,
        podcast_artwork_url=episode.podcast.artwork_url if episode.podcast else None,
        episode_guid=queue_item.episode_guid,
        episode_title=queue_item.episode_title,
        enclosure_url=queue_item.enclosure_url,
        duration_secs=queue_item.duration_secs,
        position=queue_item.position,
        progress_secs=queue_item.progress_secs,
        added_at=queue_item.added_at
    )

@router.post("/refresh")
def refresh_inbox(background_tasks: BackgroundTasks):
    """Trigger background check across all subscribed podcasts for new episodes."""
    background_tasks.add_task(check_all_podcasts_sync)
    return {"status": "ok", "message": "Background feed refresh started"}
