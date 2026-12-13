from fastapi import APIRouter, Request, Depends, Form, BackgroundTasks
from fastapi.responses import HTMLResponse, RedirectResponse
from sqlalchemy.orm import Session
from ..database import get_db
from ..models import Podcast
from ..core.auth import require_auth
from ..core.logger import log_system_event
from ..services.podcastindex import search_podcasts
from ..services.subscription_service import find_podcast, subscribe_podcast
from ..services.sync_service import poll_podcast_for_new_episodes
from .podcasts import flash_redirect

router = APIRouter(tags=["discover"], dependencies=[Depends(require_auth)])

@router.get("/discover", response_class=HTMLResponse)
def discover_page(request: Request, q: str = "", db: Session = Depends(get_db)):
    from ..main import templates
    results = []
    if q.strip():
        results = search_podcasts(q.strip())
        log_system_event("INFO", "Discover", f"Searched for '{q.strip()}', found {len(results)} results")

    return templates.TemplateResponse(request=request, name="discover.html", context={
        "request": request,
        "query": q,
        "results": results,
    })

@router.post("/discover/add")
def discover_add(
    request: Request,
    background_tasks: BackgroundTasks,
    title: str = Form(...),
    feed_url: str = Form(...),
    artwork_url: str = Form(None),
    itunes_id: str = Form(None),
    db: Session = Depends(get_db)
):
    clean_url = feed_url.strip()
    clean_itunes = itunes_id.strip() if itunes_id else None
    existing = find_podcast(db, feed_url=clean_url, itunes_id=clean_itunes)

    if existing:
        if clean_url and existing.feed_url != clean_url:
            existing.feed_url = clean_url
        if artwork_url and not existing.artwork_url:
            existing.artwork_url = artwork_url
        if clean_itunes and not existing.itunes_id:
            existing.itunes_id = clean_itunes
        db.commit()

        if existing.subscribed:
            return flash_redirect(f"/podcast/{existing.id}", "You are already subscribed to this podcast.")

        subscribe_podcast(db, existing)
        background_tasks.add_task(poll_podcast_for_new_episodes, existing, db)
        log_system_event("INFO", "Discover", f"Re-subscribed to '{existing.title}' from Discover")
        return flash_redirect(f"/podcast/{existing.id}", f"Subscribed to '{existing.title}'. Previous history & stats restored.")

    pod = Podcast(
        title=title.strip(),
        feed_url=clean_url,
        artwork_url=artwork_url or None,
        itunes_id=clean_itunes,
    )
    db.add(pod)
    db.commit()
    db.refresh(pod)

    subscribe_podcast(db, pod)
    background_tasks.add_task(poll_podcast_for_new_episodes, pod, db)

    log_system_event("INFO", "Discover", f"Subscribed to '{pod.title}' from Discover")
    return flash_redirect(f"/podcast/{pod.id}", f"Subscribed to '{pod.title}'.")
