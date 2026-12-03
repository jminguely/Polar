from typing import Dict, List, Optional, Tuple
from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.orm import Session

from ...database import get_db
from ...models import EpisodeProgress, PlayHistory, Podcast, QueueItem
from ...schemas import (
    QueueItemCreate,
    QueueItemResponse,
    QueueProgressUpdate,
    QueueReorderRequest,
)
from .progress import upsert_episode_progress

router = APIRouter(prefix="/queue", tags=["API Queue"])


def _progress_lookup_map(db: Session) -> Dict[Tuple[int, str], int]:
    rows = db.query(EpisodeProgress.podcast_id, EpisodeProgress.episode_guid, EpisodeProgress.progress_secs).all()
    return {(r[0], r[1]): r[2] for r in rows if r[1]}


def prune_finished_queue_items(db: Session) -> None:
    """Remove any queued episodes already marked finished or skipped in PlayHistory and normalize positions."""
    items = db.query(QueueItem).order_by(QueueItem.position.asc(), QueueItem.id.asc()).all()
    if not items:
        return

    finished_pairs = {
        (row[0], str(row[1]).strip())
        for row in db.query(PlayHistory.podcast_id, PlayHistory.episode_guid).all()
        if row[1]
    }

    changed = False
    remaining = []
    seen_pairs = set()
    for it in items:
        pair = (it.podcast_id, str(it.episode_guid).strip())
        if pair in finished_pairs or pair in seen_pairs:
            db.delete(it)
            changed = True
        else:
            seen_pairs.add(pair)
            remaining.append(it)

    for idx, it in enumerate(remaining):
        if it.position != idx:
            it.position = idx
            changed = True

    if changed:
        db.commit()


def _reindex_queue(db: Session) -> None:
    items = db.query(QueueItem).order_by(QueueItem.position.asc(), QueueItem.id.asc()).all()
    for idx, it in enumerate(items):
        it.position = idx
    db.commit()


def _format_queue_item(
    item: QueueItem,
    progress_map: Optional[Dict[Tuple[int, str], int]] = None,
) -> QueueItemResponse:
    resolved_progress = item.progress_secs or 0
    if progress_map is not None:
        unified = progress_map.get((item.podcast_id, str(item.episode_guid).strip()))
        if unified is not None:
            resolved_progress = unified
    return QueueItemResponse(
        id=item.id,
        podcast_id=item.podcast_id,
        podcast_title=item.podcast.title if item.podcast else None,
        podcast_artwork_url=item.podcast.artwork_url if item.podcast else None,
        episode_guid=item.episode_guid,
        episode_title=item.episode_title,
        enclosure_url=item.enclosure_url,
        duration_secs=item.duration_secs,
        position=item.position,
        progress_secs=resolved_progress,
        added_at=item.added_at,
    )


@router.get("", response_model=List[QueueItemResponse])
def get_queue(db: Session = Depends(get_db)):
    """Get all queued episodes ordered by playback position, pruned of finished items and enriched with unified progress."""
    prune_finished_queue_items(db)
    progress_map = _progress_lookup_map(db)
    items = db.query(QueueItem).join(Podcast, QueueItem.podcast_id == Podcast.id).order_by(QueueItem.position.asc()).all()
    return [_format_queue_item(it, progress_map) for it in items]


@router.post("", response_model=QueueItemResponse, status_code=201)
def add_to_queue(payload: QueueItemCreate, db: Session = Depends(get_db)):
    """Add an episode to the queue (supports Play Next / insert_after_guid and deduplication)."""
    podcast = db.query(Podcast).filter(Podcast.id == payload.podcast_id).first()
    if not podcast:
        raise HTTPException(status_code=404, detail="Podcast not found")

    clean_guid = payload.episode_guid.strip()
    ordered = db.query(QueueItem).order_by(QueueItem.position.asc(), QueueItem.id.asc()).all()

    existing = next(
        (it for it in ordered if it.podcast_id == payload.podcast_id and it.episode_guid == clean_guid),
        None,
    )

    # Determine unified saved progress
    ep_prog = db.query(EpisodeProgress).filter(
        EpisodeProgress.podcast_id == payload.podcast_id,
        EpisodeProgress.episode_guid == clean_guid,
    ).first()
    resolved_progress = ep_prog.progress_secs if ep_prog else (payload.progress_secs or 0)

    # Compute desired insertion index
    def _compute_insert_index(current_list: List[QueueItem]) -> int:
        if payload.play_next:
            if payload.insert_after_guid:
                after_clean = payload.insert_after_guid.strip()
                for idx, it in enumerate(current_list):
                    if it.episode_guid == after_clean:
                        return idx + 1
            return 0
        if payload.position is not None:
            return max(0, min(payload.position, len(current_list)))
        return len(current_list)

    if existing:
        if payload.play_next or payload.position is not None:
            remaining = [it for it in ordered if it.id != existing.id]
            target_idx = _compute_insert_index(remaining)
            remaining.insert(target_idx, existing)
            for idx, it in enumerate(remaining):
                it.position = idx
        existing.progress_secs = max(existing.progress_secs or 0, resolved_progress)
        if payload.enclosure_url and not existing.enclosure_url:
            existing.enclosure_url = payload.enclosure_url
        if payload.duration_secs and not existing.duration_secs:
            existing.duration_secs = payload.duration_secs
        db.commit()
        db.refresh(existing)
        return _format_queue_item(existing, _progress_lookup_map(db))

    target_idx = _compute_insert_index(ordered)
    item = QueueItem(
        podcast_id=payload.podcast_id,
        episode_guid=clean_guid,
        episode_title=payload.episode_title.strip(),
        enclosure_url=payload.enclosure_url,
        duration_secs=payload.duration_secs,
        position=target_idx,
        progress_secs=resolved_progress,
    )
    db.add(item)
    db.flush()

    ordered.insert(target_idx, item)
    for idx, it in enumerate(ordered):
        it.position = idx

    db.commit()
    db.refresh(item)
    return _format_queue_item(item, _progress_lookup_map(db))


@router.patch("/reorder", response_model=List[QueueItemResponse])
def reorder_queue(payload: QueueReorderRequest, db: Session = Depends(get_db)):
    """Reorder queue items based on provided item_ids or episode_guids."""
    all_items = db.query(QueueItem).order_by(QueueItem.position.asc(), QueueItem.id.asc()).all()

    if payload.episode_guids:
        by_guid = {it.episode_guid: it for it in all_items}
        reordered = []
        seen = set()
        for g in payload.episode_guids:
            clean = g.strip()
            if clean in by_guid and clean not in seen:
                reordered.append(by_guid[clean])
                seen.add(clean)
        for it in all_items:
            if it.episode_guid not in seen:
                reordered.append(it)
        for idx, it in enumerate(reordered):
            it.position = idx
    elif payload.item_ids:
        by_id = {it.id: it for it in all_items}
        reordered = []
        seen = set()
        for item_id in payload.item_ids:
            if item_id in by_id and item_id not in seen:
                reordered.append(by_id[item_id])
                seen.add(item_id)
        for it in all_items:
            if it.id not in seen:
                reordered.append(it)
        for idx, it in enumerate(reordered):
            it.position = idx

    db.commit()

    progress_map = _progress_lookup_map(db)
    items = db.query(QueueItem).join(Podcast, QueueItem.podcast_id == Podcast.id).order_by(QueueItem.position.asc()).all()
    return [_format_queue_item(it, progress_map) for it in items]


@router.patch("/{item_id}/progress", response_model=QueueItemResponse)
def update_queue_progress(item_id: int, payload: QueueProgressUpdate, db: Session = Depends(get_db)):
    """Update current listening playback position (seconds) for a queued episode and unified EpisodeProgress."""
    item = db.query(QueueItem).filter(QueueItem.id == item_id).first()
    if not item:
        raise HTTPException(status_code=404, detail="Queue item not found")

    clean_secs = max(0, payload.progress_secs)
    item.progress_secs = clean_secs
    upsert_episode_progress(
        db=db,
        podcast_id=item.podcast_id,
        episode_guid=item.episode_guid,
        progress_secs=clean_secs,
        duration_secs=item.duration_secs,
    )
    db.commit()
    db.refresh(item)

    return _format_queue_item(item, _progress_lookup_map(db))


@router.delete("/by-guid/{episode_guid:path}")
def delete_queue_item_by_guid(episode_guid: str, podcast_id: Optional[int] = None, db: Session = Depends(get_db)):
    """Remove an item from the queue by episode GUID."""
    clean_guid = str(episode_guid).strip()
    query = db.query(QueueItem).filter(QueueItem.episode_guid == clean_guid)
    if podcast_id is not None:
        query = query.filter(QueueItem.podcast_id == podcast_id)
    deleted = query.delete()
    db.commit()
    if deleted:
        _reindex_queue(db)
    return {"status": "ok", "deleted": deleted, "message": "Item removed from queue"}


@router.delete("/{item_id}")
def delete_queue_item(item_id: int, db: Session = Depends(get_db)):
    """Remove an item from the queue."""
    item = db.query(QueueItem).filter(QueueItem.id == item_id).first()
    if not item:
        raise HTTPException(status_code=404, detail="Queue item not found")

    db.delete(item)
    db.commit()
    _reindex_queue(db)
    return {"status": "ok", "message": "Item removed from queue"}


@router.post("/clear")
def clear_queue(db: Session = Depends(get_db)):
    """Clear all items from playback queue."""
    db.query(QueueItem).delete()
    db.commit()
    return {"status": "ok", "message": "Queue cleared"}
