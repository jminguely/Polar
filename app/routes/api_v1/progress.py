from datetime import datetime
from typing import List, Optional
from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.orm import Session

from ...database import get_db
from ...models import EpisodeProgress, Podcast, QueueItem
from ...schemas import EpisodeProgressResponse, EpisodeProgressUpdate

router = APIRouter(prefix="/progress", tags=["API Progress"])


def _normalize_dt(dt: Optional[datetime]) -> datetime:
    if dt is None:
        return datetime.utcnow()
    if dt.tzinfo is not None:
        return dt.replace(tzinfo=None)
    return dt


def upsert_episode_progress(
    db: Session,
    podcast_id: int,
    episode_guid: str,
    progress_secs: int,
    duration_secs: Optional[int] = None,
    updated_at: Optional[datetime] = None,
) -> Optional[EpisodeProgress]:
    """Upsert unified playback progress for an episode using last-write-wins by updated_at."""
    clean_guid = str(episode_guid).strip()
    if not clean_guid:
        return None

    clean_secs = max(0, int(progress_secs))
    incoming_dt = _normalize_dt(updated_at)

    existing = db.query(EpisodeProgress).filter(
        EpisodeProgress.podcast_id == podcast_id,
        EpisodeProgress.episode_guid == clean_guid,
    ).first()

    if existing:
        existing_dt = _normalize_dt(existing.updated_at)
        if updated_at is not None and incoming_dt < existing_dt:
            return existing
        existing.progress_secs = clean_secs
        if duration_secs is not None:
            existing.duration_secs = duration_secs
        existing.updated_at = incoming_dt
        record = existing
    else:
        record = EpisodeProgress(
            podcast_id=podcast_id,
            episode_guid=clean_guid,
            progress_secs=clean_secs,
            duration_secs=duration_secs,
            updated_at=incoming_dt,
        )
        db.add(record)

    # Mirror progress onto matching queue item if queued
    q_item = db.query(QueueItem).filter(
        QueueItem.podcast_id == podcast_id,
        QueueItem.episode_guid == clean_guid,
    ).first()
    if q_item:
        q_item.progress_secs = clean_secs

    return record


@router.get("", response_model=List[EpisodeProgressResponse])
def list_progress(podcast_id: Optional[int] = None, db: Session = Depends(get_db)):
    """List saved playback progress entries."""
    query = db.query(EpisodeProgress).filter(EpisodeProgress.progress_secs > 0)
    if podcast_id is not None:
        query = query.filter(EpisodeProgress.podcast_id == podcast_id)
    items = query.order_by(EpisodeProgress.updated_at.desc()).all()
    return [EpisodeProgressResponse.model_validate(it) for it in items]


@router.put("", response_model=EpisodeProgressResponse)
def put_progress(payload: EpisodeProgressUpdate, db: Session = Depends(get_db)):
    """Save or update playback progress for an episode."""
    podcast = db.query(Podcast).filter(Podcast.id == payload.podcast_id).first()
    if not podcast:
        raise HTTPException(status_code=404, detail="Podcast not found")

    record = upsert_episode_progress(
        db=db,
        podcast_id=payload.podcast_id,
        episode_guid=payload.episode_guid,
        progress_secs=payload.progress_secs,
        duration_secs=payload.duration_secs,
        updated_at=payload.updated_at,
    )
    db.commit()
    db.refresh(record)
    return EpisodeProgressResponse.model_validate(record)


@router.delete("/{podcast_id}/{episode_guid:path}")
def delete_progress(podcast_id: int, episode_guid: str, db: Session = Depends(get_db)):
    """Clear saved playback progress for an episode."""
    clean_guid = str(episode_guid).strip()
    db.query(EpisodeProgress).filter(
        EpisodeProgress.podcast_id == podcast_id,
        EpisodeProgress.episode_guid == clean_guid,
    ).delete()

    q_item = db.query(QueueItem).filter(
        QueueItem.podcast_id == podcast_id,
        QueueItem.episode_guid == clean_guid,
    ).first()
    if q_item:
        q_item.progress_secs = 0

    db.commit()
    return {"status": "ok", "message": "Progress cleared"}
