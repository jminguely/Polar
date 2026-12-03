from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.orm import Session

from ...database import get_db
from ...schemas import ShareLinksRequest, ShareLinksResponse
from ...services.share_service import resolve_share_links

router = APIRouter(prefix="/share", tags=["API Share"])


@router.post("/resolve", response_model=ShareLinksResponse)
def resolve_share(payload: ShareLinksRequest, db: Session = Depends(get_db)):
    """Resolve shareable links for a podcast or episode across supported services."""
    if not payload.podcast_id and not payload.feed_url:
        raise HTTPException(status_code=400, detail="Either podcast_id or feed_url is required")

    return resolve_share_links(
        db=db,
        podcast_id=payload.podcast_id,
        feed_url=payload.feed_url,
        podcast_title=payload.podcast_title,
        episode_guid=payload.episode_guid,
        episode_title=payload.episode_title,
        episode_link=payload.episode_link,
    )
