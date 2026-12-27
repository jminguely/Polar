import asyncio
import json
from datetime import datetime, timedelta
from typing import Optional, Set

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from fastapi.responses import StreamingResponse
from sqlalchemy.orm import Session

from ...database import get_db
from ...models import PlaybackSession, Podcast
from ...schemas import (
    PlaybackHandoffRequest,
    PlaybackSessionData,
    PlaybackSessionResponse,
    PlaybackSessionUpdate,
)
from .progress import upsert_episode_progress

router = APIRouter(prefix="/playback", tags=["API Playback Sync"])

SESSION_KEY = "primary"
ACTIVE_TAKEOVER_WINDOW_SECS = 30.0
MAX_EXTRAPOLATION_SECS = 120.0


class PlaybackEventBroker:
    """Lightweight in-process SSE fan-out hub for cross-device playback state."""

    def __init__(self) -> None:
        self._subscribers: Set[asyncio.Queue] = set()

    def subscribe(self) -> asyncio.Queue:
        q: asyncio.Queue = asyncio.Queue(maxsize=16)
        self._subscribers.add(q)
        return q

    def unsubscribe(self, q: asyncio.Queue) -> None:
        self._subscribers.discard(q)

    def publish(self, payload: dict) -> None:
        if not self._subscribers:
            return
        data = json.dumps(payload, default=str)
        dead = []
        for q in list(self._subscribers):
            try:
                if q.full():
                    try:
                        q.get_nowait()
                    except asyncio.QueueEmpty:
                        pass
                q.put_nowait(data)
            except Exception:
                dead.append(q)
        for q in dead:
            self._subscribers.discard(q)


broker = PlaybackEventBroker()


def _utc_now() -> datetime:
    return datetime.utcnow()


def _compute_live_position(session: PlaybackSession, now: datetime) -> float:
    base = max(0.0, float(session.position_secs or 0.0))
    if session.is_playing and session.updated_at is not None:
        elapsed = max(0.0, (now - session.updated_at).total_seconds())
        # Cap extrapolation so a crashed/offline device never runs infinitely past the end
        capped_elapsed = min(elapsed, MAX_EXTRAPOLATION_SECS)
        rate = max(0.5, min(3.0, float(session.playback_rate or 1.0)))
        base += capped_elapsed * rate
    if session.duration_secs and session.duration_secs > 0:
        base = min(base, float(session.duration_secs))
    return round(base, 2)


def _serialize_session(session: Optional[PlaybackSession], now: datetime) -> Optional[PlaybackSessionData]:
    if session is None:
        return None
    return PlaybackSessionData(
        device_id=session.device_id,
        device_name=session.device_name,
        device_platform=session.device_platform,
        podcast_id=session.podcast_id,
        podcast_title=session.podcast_title,
        podcast_artwork_url=session.podcast_artwork_url,
        feed_url=session.feed_url,
        episode_guid=session.episode_guid,
        episode_title=session.episode_title,
        enclosure_url=session.enclosure_url,
        episode_link=session.episode_link,
        position_secs=round(max(0.0, float(session.position_secs or 0.0)), 2),
        live_position_secs=_compute_live_position(session, now),
        duration_secs=session.duration_secs,
        playback_rate=float(session.playback_rate or 1.0),
        is_playing=bool(session.is_playing),
        playback_source=session.playback_source or "standalone",
        updated_at=session.updated_at or now,
    )


def _build_response(
    session: Optional[PlaybackSession],
    now: datetime,
    superseded: bool = False,
) -> PlaybackSessionResponse:
    return PlaybackSessionResponse(
        session=_serialize_session(session, now),
        server_now=now,
        superseded=superseded,
    )


def _broadcast_session(session: Optional[PlaybackSession], now: datetime) -> None:
    resp = _build_response(session, now, superseded=False)
    broker.publish(resp.model_dump(mode="json"))


@router.get("/session", response_model=PlaybackSessionResponse)
def get_playback_session(db: Session = Depends(get_db)):
    """Fetch the current cross-device playback session with live extrapolated position."""
    now = _utc_now()
    existing = db.query(PlaybackSession).filter(PlaybackSession.session_key == SESSION_KEY).first()
    return _build_response(existing, now, superseded=False)


@router.put("/session", response_model=PlaybackSessionResponse)
def upsert_playback_session(payload: PlaybackSessionUpdate, db: Session = Depends(get_db)):
    """Publish local playback state (play/pause/seek/heartbeat) and mirror into EpisodeProgress."""
    now = _utc_now()
    existing = db.query(PlaybackSession).filter(PlaybackSession.session_key == SESSION_KEY).first()

    # If another device is actively playing (updated recently) and this is a passive heartbeat/pause (force=False),
    # do NOT overwrite the active device; instead report `superseded=True` so the caller pauses gracefully.
    if (
        existing is not None
        and existing.device_id != payload.device_id
        and not payload.force
        and existing.is_playing
        and existing.updated_at is not None
        and (now - existing.updated_at) <= timedelta(seconds=ACTIVE_TAKEOVER_WINDOW_SECS)
    ):
        return _build_response(existing, now, superseded=True)

    clamped_rate = max(0.5, min(3.0, float(payload.playback_rate or 1.0)))
    clamped_pos = max(0.0, float(payload.position_secs or 0.0))
    if payload.duration_secs and payload.duration_secs > 0:
        clamped_pos = min(clamped_pos, float(payload.duration_secs))

    if existing is None:
        existing = PlaybackSession(
            session_key=SESSION_KEY,
            device_id=payload.device_id,
            device_name=payload.device_name,
            device_platform=payload.device_platform,
            podcast_id=payload.podcast_id,
            podcast_title=payload.podcast_title,
            podcast_artwork_url=payload.podcast_artwork_url,
            feed_url=payload.feed_url,
            episode_guid=payload.episode_guid,
            episode_title=payload.episode_title,
            enclosure_url=payload.enclosure_url,
            episode_link=payload.episode_link,
            position_secs=clamped_pos,
            duration_secs=payload.duration_secs,
            playback_rate=clamped_rate,
            is_playing=payload.is_playing,
            playback_source=payload.playback_source or "standalone",
            updated_at=now,
        )
        db.add(existing)
    else:
        existing.device_id = payload.device_id
        existing.device_name = payload.device_name
        existing.device_platform = payload.device_platform
        existing.podcast_id = payload.podcast_id
        existing.podcast_title = payload.podcast_title
        existing.podcast_artwork_url = payload.podcast_artwork_url
        existing.feed_url = payload.feed_url
        existing.episode_guid = payload.episode_guid
        existing.episode_title = payload.episode_title
        existing.enclosure_url = payload.enclosure_url
        existing.episode_link = payload.episode_link
        existing.position_secs = clamped_pos
        existing.duration_secs = payload.duration_secs
        existing.playback_rate = clamped_rate
        existing.is_playing = payload.is_playing
        existing.playback_source = payload.playback_source or "standalone"
        existing.updated_at = now

    # Mirror progress into unified EpisodeProgress table if podcast exists locally
    if payload.podcast_id and payload.podcast_id > 0 and clamped_pos > 5:
        pod_exists = db.query(Podcast.id).filter(Podcast.id == payload.podcast_id).first()
        if pod_exists:
            upsert_episode_progress(
                db=db,
                podcast_id=payload.podcast_id,
                episode_guid=payload.episode_guid,
                progress_secs=int(clamped_pos),
                duration_secs=payload.duration_secs,
                updated_at=now,
            )

    db.commit()
    db.refresh(existing)
    _broadcast_session(existing, now)
    return _build_response(existing, now, superseded=False)


@router.post("/handoff", response_model=PlaybackSessionResponse)
def handoff_playback_session(payload: PlaybackHandoffRequest, db: Session = Depends(get_db)):
    """Atomically transfer active playback ownership ('Listen Here') to the requesting device."""
    now = _utc_now()
    existing = db.query(PlaybackSession).filter(PlaybackSession.session_key == SESSION_KEY).first()
    if existing is None:
        raise HTTPException(status_code=404, detail="No active playback session to transfer")

    # Preserve exact live position from previous device unless explicitly overridden
    live_pos = (
        max(0.0, float(payload.position_secs))
        if payload.position_secs is not None
        else _compute_live_position(existing, now)
    )
    if existing.duration_secs and existing.duration_secs > 0:
        live_pos = min(live_pos, float(existing.duration_secs))

    existing.device_id = payload.device_id
    existing.device_name = payload.device_name
    existing.device_platform = payload.device_platform
    existing.position_secs = live_pos
    existing.is_playing = True
    existing.updated_at = now

    if existing.podcast_id and existing.podcast_id > 0 and live_pos > 5:
        pod_exists = db.query(Podcast.id).filter(Podcast.id == existing.podcast_id).first()
        if pod_exists:
            upsert_episode_progress(
                db=db,
                podcast_id=existing.podcast_id,
                episode_guid=existing.episode_guid,
                progress_secs=int(live_pos),
                duration_secs=existing.duration_secs,
                updated_at=now,
            )

    db.commit()
    db.refresh(existing)
    _broadcast_session(existing, now)
    return _build_response(existing, now, superseded=False)


@router.delete("/session")
def clear_playback_session(
    device_id: Optional[str] = Query(None),
    force: bool = Query(False),
    db: Session = Depends(get_db),
):
    """Clear the active playback session (only if owned by caller unless force=true)."""
    now = _utc_now()
    existing = db.query(PlaybackSession).filter(PlaybackSession.session_key == SESSION_KEY).first()
    if existing is None:
        return {"status": "ok", "cleared": False}

    if not force and device_id and existing.device_id != device_id:
        return {"status": "ok", "cleared": False}

    db.delete(existing)
    db.commit()
    _broadcast_session(None, now)
    return {"status": "ok", "cleared": True}


@router.get("/events")
async def stream_playback_events(request: Request, db: Session = Depends(get_db)):
    """Server-Sent Events stream pushing immediate cross-device playback & handoff updates."""
    now = _utc_now()
    existing = db.query(PlaybackSession).filter(PlaybackSession.session_key == SESSION_KEY).first()
    initial_payload = json.dumps(_build_response(existing, now).model_dump(mode="json"), default=str)

    queue = broker.subscribe()

    async def event_generator():
        try:
            yield f"event: session\ndata: {initial_payload}\n\n"
            while True:
                if await request.is_disconnected():
                    break
                try:
                    data = await asyncio.wait_for(queue.get(), timeout=25.0)
                    yield f"event: session\ndata: {data}\n\n"
                except asyncio.TimeoutError:
                    yield ": keepalive\n\n"
        finally:
            broker.unsubscribe(queue)

    return StreamingResponse(
        event_generator(),
        media_type="text/event-stream",
        headers={
            "Cache-Control": "no-cache",
            "Connection": "keep-alive",
            "X-Accel-Buffering": "no",
        },
    )
