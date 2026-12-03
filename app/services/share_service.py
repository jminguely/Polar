import re
import time
from typing import Dict, List, Optional, Tuple
from urllib.parse import urlparse
import requests
from sqlalchemy.orm import Session

from ..models import Podcast
from ..schemas import ShareLinkItem, ShareLinksResponse
from ..core.logger import log_system_event
from .podcastindex import get_podcast_by_feed_url
from .feed_parser import fetch_feed_episodes_with_meta

# In-memory TTL cache for Apple iTunes episode lookups: itunes_id -> (episodes_list, timestamp)
_APPLE_EPISODE_CACHE: Dict[str, Tuple[List[dict], float]] = {}
_APPLE_CACHE_TTL = 1800  # 30 minutes


def _norm_url(url: Optional[str]) -> str:
    if not url:
        return ""
    u = url.strip()
    if not u:
        return ""
    parsed = urlparse(u)
    host = (parsed.netloc or "").lower()
    path = (parsed.path or "").rstrip("/")
    query = f"?{parsed.query}" if parsed.query else ""
    return f"{host}{path}{query}"


def _is_valid_http_url(url: Optional[str]) -> bool:
    if not url:
        return False
    u = url.strip()
    return u.startswith("http://") or u.startswith("https://")


def _norm_title(title: Optional[str]) -> str:
    if not title:
        return ""
    return re.sub(r"\s+", " ", title).strip().lower()


def _extract_acast_show_slug(feed_url: Optional[str], website_url: Optional[str], episode_link: Optional[str]) -> Optional[str]:
    for candidate in (episode_link, website_url, feed_url):
        if not candidate:
            continue
        parsed = urlparse(candidate.strip())
        host = (parsed.netloc or "").lower()
        parts = [p for p in parsed.path.split("/") if p]
        if host in ("feeds.acast.com", "rss.acast.com"):
            if len(parts) >= 3 and parts[0] == "public" and parts[1] == "shows":
                return parts[2]
            if len(parts) >= 1 and host == "rss.acast.com":
                return parts[0]
        elif host == "shows.acast.com" and len(parts) >= 1:
            return parts[0]
        elif host == "play.acast.com" and len(parts) >= 2 and parts[0] == "s":
            return parts[1]
    return None


def _is_acast_url(url: Optional[str]) -> bool:
    if not _is_valid_http_url(url):
        return False
    host = (urlparse(url.strip()).netloc or "").lower()
    return host.endswith("acast.com") or host == "aca.st"


def _lookup_itunes_id_via_apple_search(feed_url: Optional[str], title: Optional[str]) -> Optional[str]:
    if not title and not feed_url:
        return None
    term = (title or "").strip() or (feed_url or "").strip()
    try:
        res = requests.get(
            "https://itunes.apple.com/search",
            params={"media": "podcast", "term": term, "limit": 10},
            headers={"User-Agent": "Polarr/2.0"},
            timeout=8,
        )
        if not res.ok:
            return None
        results = res.json().get("results", [])
        target_feed = _norm_url(feed_url)
        if target_feed:
            for r in results:
                if _norm_url(r.get("feedUrl")) == target_feed and r.get("collectionId"):
                    return str(r["collectionId"])

        target_title = _norm_title(title)
        if target_title:
            exact_matches = [
                r for r in results
                if _norm_title(r.get("collectionName")) == target_title and r.get("collectionId")
            ]
            if len(exact_matches) == 1:
                return str(exact_matches[0]["collectionId"])
    except Exception as e:
        log_system_event("WARN", "Share", f"Apple iTunes search lookup failed: {e}")
    return None


def _resolve_itunes_id(
    podcast: Optional[Podcast],
    feed_url: Optional[str],
    podcast_title: Optional[str],
    db: Session,
) -> Tuple[Optional[str], Optional[str]]:
    """Resolve (itunes_id, website_url) using DB cache -> PodcastIndex -> Apple Search."""
    itunes_id = podcast.itunes_id if podcast and podcast.itunes_id else None
    website_url = podcast.website_url if podcast and podcast.website_url else None

    if not itunes_id and feed_url:
        pi_data = get_podcast_by_feed_url(feed_url)
        if pi_data:
            raw_id = pi_data.get("itunesId")
            if raw_id:
                itunes_id = str(raw_id)
            if not website_url and _is_valid_http_url(pi_data.get("link")):
                website_url = pi_data["link"].strip()

    if not itunes_id:
        itunes_id = _lookup_itunes_id_via_apple_search(feed_url, podcast_title)

    # Persist resolved metadata on Podcast row if present
    if podcast is not None:
        changed = False
        if itunes_id and podcast.itunes_id != itunes_id:
            podcast.itunes_id = itunes_id
            changed = True
        if website_url and not podcast.website_url:
            podcast.website_url = website_url
            changed = True
        if changed:
            try:
                db.commit()
            except Exception:
                db.rollback()

    return itunes_id, website_url


def _lookup_apple_episode_url(
    itunes_id: str,
    episode_guid: Optional[str],
    episode_title: Optional[str],
) -> Optional[str]:
    now = time.time()
    episodes: Optional[List[dict]] = None

    cached = _APPLE_EPISODE_CACHE.get(itunes_id)
    if cached and (now - cached[1]) < _APPLE_CACHE_TTL:
        episodes = cached[0]
    else:
        try:
            res = requests.get(
                "https://itunes.apple.com/lookup",
                params={"id": itunes_id, "entity": "podcastEpisode", "limit": 200},
                headers={"User-Agent": "Polarr/2.0"},
                timeout=8,
            )
            if res.ok:
                all_results = res.json().get("results", [])
                episodes = [r for r in all_results if r.get("wrapperType") == "podcastEpisode"]
                _APPLE_EPISODE_CACHE[itunes_id] = (episodes, now)
        except Exception as e:
            log_system_event("WARN", "Share", f"Apple episode lookup failed for id={itunes_id}: {e}")
            return None

    if not episodes:
        return None

    clean_guid = (episode_guid or "").strip()
    norm_ep_title = _norm_title(episode_title)

    matched = None
    if clean_guid:
        for ep in episodes:
            if (ep.get("episodeGuid") or "").strip() == clean_guid:
                matched = ep
                break

    if not matched and norm_ep_title:
        for ep in episodes:
            if _norm_title(ep.get("trackName")) == norm_ep_title:
                matched = ep
                break

    if not matched:
        return None

    if _is_valid_http_url(matched.get("trackViewUrl")):
        return matched["trackViewUrl"].strip()
    if matched.get("trackId"):
        return f"https://podcasts.apple.com/podcast/id{itunes_id}?i={matched['trackId']}"
    return None


def resolve_share_links(
    db: Session,
    podcast_id: Optional[int] = None,
    feed_url: Optional[str] = None,
    podcast_title: Optional[str] = None,
    episode_guid: Optional[str] = None,
    episode_title: Optional[str] = None,
    episode_link: Optional[str] = None,
) -> ShareLinksResponse:
    """
    Resolve minimal share links for a podcast or episode:
    Apple Podcasts, Acast (when hosted on Acast), Original Webpage, and Raw RSS Feed.
    """
    podcast: Optional[Podcast] = None
    if podcast_id:
        podcast = db.query(Podcast).filter(Podcast.id == podcast_id).first()
    if not podcast and feed_url:
        clean_feed = feed_url.strip()
        podcast = db.query(Podcast).filter(Podcast.feed_url == clean_feed).first()

    resolved_feed_url = (podcast.feed_url if podcast else feed_url) or ""
    resolved_podcast_title = (podcast.title if podcast else podcast_title) or "Podcast"
    is_episode = bool(episode_guid or episode_title)

    itunes_id, website_url = _resolve_itunes_id(
        podcast=podcast,
        feed_url=resolved_feed_url,
        podcast_title=resolved_podcast_title,
        db=db,
    )

    resolved_episode_link = episode_link.strip() if episode_link else ""

    # Populate missing website_url or episode_link from RSS feed (cached)
    if resolved_feed_url and (not website_url or (is_episode and not resolved_episode_link)):
        feed_eps, _, feed_meta = fetch_feed_episodes_with_meta(resolved_feed_url)
        if not website_url and _is_valid_http_url(feed_meta.get("website_url")):
            website_url = feed_meta["website_url"].strip()
            if podcast and not podcast.website_url:
                podcast.website_url = website_url
                try:
                    db.commit()
                except Exception:
                    db.rollback()
        if is_episode and not resolved_episode_link and feed_eps:
            clean_guid = (episode_guid or "").strip()
            norm_ep_title = _norm_title(episode_title)
            for ep in feed_eps:
                if (clean_guid and ep.get("guid") == clean_guid) or (
                    norm_ep_title and _norm_title(ep.get("title")) == norm_ep_title
                ):
                    if _is_valid_http_url(ep.get("link")):
                        resolved_episode_link = ep["link"].strip()
                    break

    links: List[ShareLinkItem] = []
    seen_urls: set = set()

    def _add_link(service: str, label: str, url: Optional[str], is_ep_specific: bool) -> None:
        if not _is_valid_http_url(url):
            return
        clean = url.strip()
        key = _norm_url(clean)
        if not key or key in seen_urls:
            return
        seen_urls.add(key)
        links.append(
            ShareLinkItem(
                service=service,
                label=label,
                url=clean,
                is_episode_specific=is_ep_specific,
            )
        )

    # 1. Apple Podcasts
    if itunes_id:
        show_apple_url = f"https://podcasts.apple.com/podcast/id{itunes_id}"
        if is_episode:
            ep_apple_url = _lookup_apple_episode_url(itunes_id, episode_guid, episode_title)
            if ep_apple_url:
                _add_link("apple_podcasts", "Apple Podcasts", ep_apple_url, True)
            else:
                _add_link("apple_podcasts", "Apple Podcasts (Show)", show_apple_url, False)
        else:
            _add_link("apple_podcasts", "Apple Podcasts", show_apple_url, False)

    # 2. Acast (only if hosted on Acast)
    acast_slug = _extract_acast_show_slug(resolved_feed_url, website_url, resolved_episode_link)
    if is_episode:
        if _is_acast_url(resolved_episode_link):
            _add_link("acast", "Acast", resolved_episode_link, True)
        elif acast_slug:
            _add_link("acast", "Acast (Show)", f"https://shows.acast.com/{acast_slug}", False)
    else:
        if _is_acast_url(website_url):
            _add_link("acast", "Acast", website_url, False)
        elif acast_slug:
            _add_link("acast", "Acast", f"https://shows.acast.com/{acast_slug}", False)

    # 3. Original Webpage (deduplicated against Acast & RSS feed URL)
    feed_norm = _norm_url(resolved_feed_url)
    if is_episode:
        if _is_valid_http_url(resolved_episode_link) and _norm_url(resolved_episode_link) != feed_norm:
            _add_link("webpage", "Original Webpage", resolved_episode_link, True)
        elif _is_valid_http_url(website_url) and _norm_url(website_url) != feed_norm:
            _add_link("webpage", "Podcast Website", website_url, False)
    else:
        if _is_valid_http_url(website_url) and _norm_url(website_url) != feed_norm:
            _add_link("webpage", "Original Webpage", website_url, False)

    # 4. Raw RSS Feed
    if _is_valid_http_url(resolved_feed_url):
        _add_link("rss", "RSS Feed", resolved_feed_url, False)

    return ShareLinksResponse(
        target_type="episode" if is_episode else "podcast",
        title=(episode_title or resolved_podcast_title) if is_episode else resolved_podcast_title,
        links=links,
    )
