import pytest
from datetime import datetime, timedelta
from app.models import Podcast, Subscription, PlayHistory, NewEpisode, QueueItem, ChapterBookmark


def _create_subscribed_podcast(db_session, title: str, feed_url: str) -> Podcast:
    pod = Podcast(title=title, feed_url=feed_url)
    db_session.add(pod)
    db_session.commit()
    db_session.add(Subscription(podcast_id=pod.id))
    db_session.commit()
    db_session.refresh(pod)
    return pod

def test_podcasts_crud(client, db_session):
    # 1. Create podcast
    res = client.post("/api/v1/podcasts", json={
        "title": "Tech Talk",
        "feed_url": "https://example.com/feed.xml",
        "artwork_url": "https://example.com/art.jpg",
        "sync_order": "newest_first",
        "sync_limit": 10
    })
    assert res.status_code == 201
    data = res.json()
    assert data["title"] == "Tech Talk"
    assert data["subscribed"] is True
    pod_id = data["id"]

    # 2. List podcasts
    res = client.get("/api/v1/podcasts")
    assert res.status_code == 200
    pods = res.json()
    assert len(pods) == 1
    assert pods[0]["id"] == pod_id

    # 3. Get single podcast
    res = client.get(f"/api/v1/podcasts/{pod_id}")
    assert res.status_code == 200
    assert res.json()["title"] == "Tech Talk"

    # 4. Update podcast
    res = client.patch(f"/api/v1/podcasts/{pod_id}", json={
        "sync_limit": 20,
        "sync_order": "oldest_first"
    })
    assert res.status_code == 200
    assert res.json()["sync_limit"] == 20
    assert res.json()["sync_order"] == "oldest_first"

    # 5. Delete podcast (soft delete)
    res = client.delete(f"/api/v1/podcasts/{pod_id}")
    assert res.status_code == 200
    res = client.get(f"/api/v1/podcasts/{pod_id}")
    assert res.json()["subscribed"] is False


def test_inbox_flow(client, db_session):
    # Setup podcast
    pod = _create_subscribed_podcast(db_session, "News Daily", "https://example.com/news.xml")

    # Add inbox items
    ep1 = NewEpisode(
        podcast_id=pod.id,
        episode_guid="guid-101",
        title="Episode 101: Morning Brief",
        description="Daily news update",
        enclosure_url="https://example.com/ep101.mp3",
        duration_secs=900,
        pub_date=datetime.utcnow() - timedelta(hours=2)
    )
    ep2 = NewEpisode(
        podcast_id=pod.id,
        episode_guid="guid-102",
        title="Episode 102: Evening Brief",
        description="Evening summary",
        enclosure_url="https://example.com/ep102.mp3",
        duration_secs=1200,
        pub_date=datetime.utcnow() - timedelta(hours=1)
    )
    db_session.add_all([ep1, ep2])
    db_session.commit()

    # 1. Fetch inbox
    res = client.get("/api/v1/inbox")
    assert res.status_code == 200
    items = res.json()
    assert len(items) == 2
    assert items[0]["title"] == "Episode 102: Evening Brief"  # newest first

    # 2. Dismiss & undismiss item
    res = client.post(f"/api/v1/inbox/{ep1.id}/dismiss")
    assert res.status_code == 200
    res = client.get("/api/v1/inbox")
    items = res.json()
    assert len(items) == 1
    assert items[0]["id"] == ep2.id

    res = client.post(f"/api/v1/inbox/{ep1.id}/undismiss")
    assert res.status_code == 200
    res = client.get("/api/v1/inbox")
    assert len(res.json()) == 2

    # 3. Skip & unskip item (True Skip -> PlayHistory + dismissed, Undo -> restored)
    res = client.post(f"/api/v1/inbox/{ep1.id}/skip")
    assert res.status_code == 200
    assert res.json()["skipped"] is True
    res = client.get("/api/v1/inbox")
    assert len(res.json()) == 1
    skipped_row = db_session.query(PlayHistory).filter(
        PlayHistory.podcast_id == pod.id,
        PlayHistory.episode_guid == "guid-101",
    ).first()
    assert skipped_row is not None
    assert skipped_row.is_skipped is True

    res = client.post(f"/api/v1/inbox/{ep1.id}/unskip")
    assert res.status_code == 200
    assert res.json()["skipped"] is False
    assert db_session.query(PlayHistory).filter(
        PlayHistory.podcast_id == pod.id,
        PlayHistory.episode_guid == "guid-101",
    ).first() is None
    assert len(client.get("/api/v1/inbox").json()) == 2

    # 4. Queue item from inbox (adds to queue and removes from inbox)
    res = client.post(f"/api/v1/inbox/{ep2.id}/queue")
    assert res.status_code == 200
    q_data = res.json()
    assert q_data["episode_guid"] == "guid-102"
    assert q_data["position"] == 0

    # Verify queue contains it and inbox no longer lists ep2
    q_res = client.get("/api/v1/queue")
    assert q_res.status_code == 200
    assert len(q_res.json()) == 1
    inbox_ids = [it["id"] for it in client.get("/api/v1/inbox").json()]
    assert ep2.id not in inbox_ids


def test_journal_and_bookmarks(client, db_session):
    pod = _create_subscribed_podcast(db_session, "Science Weekly", "https://example.com/science.xml")

    # 1. Create journal entry
    res = client.post("/api/v1/journal", json={
        "podcast_id": pod.id,
        "episode_guid": "sci-42",
        "episode_title": "Quantum Physics Explained",
        "completion_type": "finished",
        "episode_duration_secs": 3600,
        "time_listened_secs": 3550,
        "rating": 5,
        "personal_note": "Fascinating discussion on entanglement."
    })
    assert res.status_code == 201
    entry = res.json()
    assert entry["episode_guid"] == "sci-42"
    assert entry["rating"] == 5
    entry_id = entry["id"]

    # 2. Add bookmark
    bm_res = client.post(f"/api/v1/journal/{entry_id}/bookmarks", json={
        "timestamp_secs": 1420,
        "label": "Great explanation of Bell's theorem"
    })
    assert bm_res.status_code == 201
    bm = bm_res.json()
    assert bm["timestamp_secs"] == 1420
    bm_id = bm["id"]

    # 3. Get entry with bookmarks
    get_res = client.get(f"/api/v1/journal/{entry_id}")
    assert get_res.status_code == 200
    assert len(get_res.json()["bookmarks"]) == 1

    # 4. Update entry
    patch_res = client.patch(f"/api/v1/journal/{entry_id}", json={
        "personal_note": "Updated note: will re-listen."
    })
    assert patch_res.status_code == 200
    assert patch_res.json()["personal_note"] == "Updated note: will re-listen."

    # 5. Delete bookmark
    del_bm = client.delete(f"/api/v1/journal/bookmarks/{bm_id}")
    assert del_bm.status_code == 200

    # 6. Delete journal entry
    del_entry = client.delete(f"/api/v1/journal/{entry_id}")
    assert del_entry.status_code == 200


def test_queue_management(client, db_session):
    pod = _create_subscribed_podcast(db_session, "History Cast", "https://example.com/hist.xml")

    # Add 3 items to queue
    q1 = client.post("/api/v1/queue", json={
        "podcast_id": pod.id,
        "episode_guid": "h-1",
        "episode_title": "Rome Pt 1",
        "duration_secs": 1800
    }).json()

    q2 = client.post("/api/v1/queue", json={
        "podcast_id": pod.id,
        "episode_guid": "h-2",
        "episode_title": "Rome Pt 2",
        "duration_secs": 1900
    }).json()

    q3 = client.post("/api/v1/queue", json={
        "podcast_id": pod.id,
        "episode_guid": "h-3",
        "episode_title": "Rome Pt 3",
        "duration_secs": 2000
    }).json()

    # Verify positions
    queue = client.get("/api/v1/queue").json()
    assert len(queue) == 3
    assert [x["position"] for x in queue] == [0, 1, 2]

    # Update progress on item 1
    prog_res = client.patch(f"/api/v1/queue/{q1['id']}/progress", json={"progress_secs": 500})
    assert prog_res.status_code == 200
    assert prog_res.json()["progress_secs"] == 500

    # Reorder queue (swap 1 and 3)
    reorder_res = client.patch("/api/v1/queue/reorder", json={
        "item_ids": [q3["id"], q2["id"], q1["id"]]
    })
    assert reorder_res.status_code == 200
    reordered = reorder_res.json()
    assert reordered[0]["id"] == q3["id"]
    assert reordered[2]["id"] == q1["id"]

    # Clear queue
    clear_res = client.post("/api/v1/queue/clear")
    assert clear_res.status_code == 200
    assert len(client.get("/api/v1/queue").json()) == 0


def test_sync_push_and_pull(client, db_session):
    pod = _create_subscribed_podcast(db_session, "Sync Podcast", "https://example.com/sync.xml")

    # Register device
    reg_res = client.post("/api/v1/sync/register", json={
        "device_id": "iphone-15-pro-xyz",
        "device_name": "Julien's iPhone"
    })
    assert reg_res.status_code == 200
    assert reg_res.json()["device_id"] == "iphone-15-pro-xyz"

    # Push batch
    push_res = client.post("/api/v1/sync/push", json={
        "device_id": "iphone-15-pro-xyz",
        "journal_entries": [
            {
                "podcast_id": pod.id,
                "episode_guid": "sync-ep-1",
                "episode_title": "Sync Episode 1",
                "completion_type": "finished",
                "episode_duration_secs": 1800,
                "time_listened_secs": 1800,
                "rating": 4
            }
        ],
        "queue_items": [
            {
                "podcast_id": pod.id,
                "episode_guid": "sync-ep-2",
                "episode_title": "Sync Episode 2",
                "duration_secs": 2400
            }
        ]
    })
    assert push_res.status_code == 200
    assert push_res.json()["synced_journal_entries"] == 1

    # Pull
    pull_res = client.get("/api/v1/sync/pull")
    assert pull_res.status_code == 200
    pull_data = pull_res.json()
    assert len(pull_data["journal_entries"]) == 1
    assert len(pull_data["subscriptions"]) == 1
    assert len(pull_data["queue_items"]) == 1


def test_stats_endpoints(client, db_session):
    pod = _create_subscribed_podcast(db_session, "Data Stories", "https://example.com/data.xml")

    h1 = PlayHistory(
        podcast_id=pod.id,
        episode_guid="d-1",
        episode_title="Data Ep 1",
        is_skipped=False,
        completion_type="finished",
        time_listened_secs=3600,
        rating=5,
        played_at=datetime.utcnow() - timedelta(days=2)
    )
    h2 = PlayHistory(
        podcast_id=pod.id,
        episode_guid="d-2",
        episode_title="Data Ep 2",
        is_skipped=True,
        completion_type="skipped",
        time_listened_secs=120,
        played_at=datetime.utcnow() - timedelta(days=1)
    )
    db_session.add_all([h1, h2])
    db_session.commit()

    # Overview
    ov_res = client.get("/api/v1/stats/overview")
    assert ov_res.status_code == 200
    ov = ov_res.json()
    assert ov["total_episodes_listened"] == 1
    assert ov["total_episodes_skipped"] == 1
    assert ov["total_hours_listened"] == 1.0

    # By-podcast
    bp_res = client.get("/api/v1/stats/by-podcast")
    assert bp_res.status_code == 200
    bp = bp_res.json()
    assert len(bp) == 1
    assert bp[0]["listened_count"] == 1
    assert bp[0]["average_rating"] == 5.0

    # Heatmap
    hm_res = client.get("/api/v1/stats/heatmap")
    assert hm_res.status_code == 200
    assert len(hm_res.json()) == 7 * 24

    # Top podcasts
    top_res = client.get("/api/v1/stats/top?period=all")
    assert top_res.status_code == 200
    assert len(top_res.json()) == 1

def test_toggle_episode_skip(client, db_session):
    pod = _create_subscribed_podcast(db_session, "Skip Test Pod", "https://example.com/skip.xml")

    # 1. Skip episode
    res = client.post(f"/api/v1/podcasts/{pod.id}/episodes/test-guid-123/toggle-skip")
    assert res.status_code == 200
    data = res.json()
    assert data["skipped"] is True

    hist = db_session.query(PlayHistory).filter(PlayHistory.podcast_id == pod.id, PlayHistory.episode_guid == "test-guid-123").first()
    assert hist is not None
    assert hist.is_skipped is True
    assert hist.completion_type == "skipped"

    # 2. Unskip episode
    res2 = client.post(f"/api/v1/podcasts/{pod.id}/episodes/test-guid-123/toggle-skip")
    assert res2.status_code == 200
    data2 = res2.json()
    assert data2["skipped"] is False

    hist2 = db_session.query(PlayHistory).filter(PlayHistory.podcast_id == pod.id, PlayHistory.episode_guid == "test-guid-123").first()
    assert hist2 is None


def test_json_skip_endpoint_with_url_guid_and_inbox_filtering(client, db_session):
    pod = _create_subscribed_podcast(db_session, "URL Guid Pod", "https://example.com/urlguid.xml")
    url_guid = "https://example.com/podcasts/ep?id=42&ref=rss#part1"

    # Seed duplicate NewEpisode rows with the same URL GUID
    ep_a = NewEpisode(podcast_id=pod.id, episode_guid=url_guid, title="URL Episode", duration_secs=1800)
    ep_b = NewEpisode(podcast_id=pod.id, episode_guid=url_guid, title="URL Episode (dup)", duration_secs=1800)
    ep_other = NewEpisode(podcast_id=pod.id, episode_guid="https://example.com/podcasts/ep-43", title="Other Episode", duration_secs=900)
    db_session.add_all([ep_a, ep_b, ep_other])
    db_session.commit()

    # 1. Skip via JSON-body endpoint preserves exact URL GUID, title, duration, and dismisses all matching inbox rows
    res = client.post(f"/api/v1/podcasts/{pod.id}/episodes/skip", json={
        "episode_guid": url_guid,
        "skipped": True,
        "episode_title": "URL Episode",
        "episode_duration_secs": 1800,
    })
    assert res.status_code == 200
    assert res.json()["skipped"] is True

    hist = db_session.query(PlayHistory).filter(
        PlayHistory.podcast_id == pod.id,
        PlayHistory.episode_guid == url_guid,
    ).first()
    assert hist is not None
    assert hist.is_skipped is True
    assert hist.episode_title == "URL Episode"
    assert hist.episode_duration_secs == 1800

    # Both duplicate NewEpisode rows are dismissed and hidden from GET /inbox
    inbox = client.get("/api/v1/inbox").json()
    assert [it["episode_guid"] for it in inbox] == ["https://example.com/podcasts/ep-43"]

    # 2. Even if an inbox row somehow has is_dismissed=False while in PlayHistory, GET /inbox still excludes it
    ep_a.is_dismissed = False
    db_session.commit()
    inbox_filtered = client.get("/api/v1/inbox").json()
    assert [it["episode_guid"] for it in inbox_filtered] == ["https://example.com/podcasts/ep-43"]

    # 3. Unskip via JSON-body endpoint removes the skipped PlayHistory row
    res_unskip = client.post(f"/api/v1/podcasts/{pod.id}/episodes/skip", json={
        "episode_guid": url_guid,
        "skipped": False,
    })
    assert res_unskip.status_code == 200
    assert res_unskip.json()["skipped"] is False
    assert db_session.query(PlayHistory).filter(
        PlayHistory.podcast_id == pod.id,
        PlayHistory.episode_guid == url_guid,
    ).first() is None


def test_sync_push_skip_dismisses_inbox_and_preserves_unskip(client, db_session):
    pod = _create_subscribed_podcast(db_session, "Sync Skip Pod", "https://example.com/syncskip.xml")
    ep = NewEpisode(
        podcast_id=pod.id,
        episode_guid="https://cdn.example.com/ep/99",
        title="Episode 99",
        duration_secs=1500,
    )
    db_session.add(ep)
    db_session.commit()
    db_session.refresh(ep)

    # Push skip via /sync/push (fallback path when offline or older backend)
    push_res = client.post("/api/v1/sync/push", json={
        "device_id": "ios-test",
        "journal_entries": [{
            "podcast_id": pod.id,
            "episode_guid": "https://cdn.example.com/ep/99",
            "episode_title": "Episode 99",
            "completion_type": "skipped",
            "episode_duration_secs": 1500,
            "time_listened_secs": 0,
        }],
    })
    assert push_res.status_code == 200
    assert client.get("/api/v1/inbox").json() == []

    # NewEpisode row is kept dismissed (not deleted), so Undo via /inbox/{id}/unskip still works
    db_session.refresh(ep)
    assert ep.is_dismissed is True

    undo_res = client.post(f"/api/v1/inbox/{ep.id}/unskip")
    assert undo_res.status_code == 200
    assert len(client.get("/api/v1/inbox").json()) == 1

def test_search_preview_and_local(client, db_session, monkeypatch):
    pod = _create_subscribed_podcast(db_session, "Discover Pod", "https://example.com/discover.xml")

    # Local search
    res = client.get("/api/v1/search/local?q=Discover")
    assert res.status_code == 200
    data = res.json()
    assert len(data["podcasts"]) == 1
    assert data["podcasts"][0]["title"] == "Discover Pod"

    # Preview endpoint with mock response
    sample_xml = b"""<?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0">
      <channel>
        <title>Preview Show</title>
        <description>Preview Description</description>
        <link>https://example.com</link>
        <item>
          <title>Ep 1</title>
          <guid>ep-1</guid>
          <enclosure url="https://example.com/ep1.mp3" type="audio/mpeg" />
        </item>
      </channel>
    </rss>"""

    class MockResponse:
        content = sample_xml
        status_code = 200
        def raise_for_status(self): pass

    import requests
    monkeypatch.setattr(requests, "get", lambda *args, **kwargs: MockResponse())

    prev_res = client.post("/api/v1/search/preview", json={"feed_url": "https://example.com/preview.xml"})
    assert prev_res.status_code == 200
    prev_data = prev_res.json()
    assert prev_data["title"] == "Preview Show"
    assert prev_data["description"] == "Preview Description"
    assert prev_data["subscribed"] is False
    assert len(prev_data["episodes"]) == 1
    assert prev_data["episodes"][0]["guid"] == "ep-1"

