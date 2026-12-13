from datetime import datetime, timedelta
from app.models import EpisodeProgress, PlayHistory, Podcast, Subscription, QueueItem
from app.services import feed_parser, share_service


def test_unified_episode_progress_and_queue_resume(client, db_session):
    pod = Podcast(title="Progress Pod", feed_url="https://example.com/prog.xml")
    db_session.add(pod)
    db_session.commit()
    db_session.add(Subscription(podcast_id=pod.id))
    db_session.commit()
    db_session.refresh(pod)

    # 1. Save progress for an episode played OUTSIDE the queue
    t1 = datetime(2026, 12, 1, 10, 0, 0)
    res = client.put("/api/v1/progress", json={
        "podcast_id": pod.id,
        "episode_guid": "ep-1",
        "progress_secs": 420,
        "duration_secs": 1800,
        "updated_at": t1.isoformat(),
    })
    assert res.status_code == 200
    assert res.json()["progress_secs"] == 420

    # Stale timestamp should not overwrite newer progress
    older = t1 - timedelta(minutes=5)
    res_old = client.put("/api/v1/progress", json={
        "podcast_id": pod.id,
        "episode_guid": "ep-1",
        "progress_secs": 100,
        "updated_at": older.isoformat(),
    })
    assert res_old.status_code == 200
    assert res_old.json()["progress_secs"] == 420

    # 2. Add ep-1 to queue with progress_secs=0 -> queue should inherit unified progress (420s)!
    q_res = client.post("/api/v1/queue", json={
        "podcast_id": pod.id,
        "episode_guid": "ep-1",
        "episode_title": "Episode 1",
        "enclosure_url": "https://example.com/ep1.mp3",
        "duration_secs": 1800,
        "progress_secs": 0,
    })
    assert q_res.status_code == 201
    assert q_res.json()["progress_secs"] == 420

    # 3. Updating progress via /api/v1/progress updates queue item too
    t2 = t1 + timedelta(minutes=2)
    client.put("/api/v1/progress", json={
        "podcast_id": pod.id,
        "episode_guid": "ep-1",
        "progress_secs": 615,
        "updated_at": t2.isoformat(),
    })
    q_list = client.get("/api/v1/queue").json()
    assert len(q_list) == 1
    assert q_list[0]["progress_secs"] == 615

    # 4. Finishing the episode outside the queue removes it from queue AND clears progress!
    j_res = client.post("/api/v1/journal", json={
        "podcast_id": pod.id,
        "episode_guid": "ep-1",
        "episode_title": "Episode 1",
        "completion_type": "finished",
        "episode_duration_secs": 1800,
        "time_listened_secs": 1790,
    })
    assert j_res.status_code == 201
    assert client.get("/api/v1/queue").json() == []
    assert client.get("/api/v1/progress").json() == []


def test_queue_play_next_dedup_reorder_and_prune(client, db_session):
    pod = Podcast(title="Queue Pod", feed_url="https://example.com/q.xml")
    db_session.add(pod)
    db_session.commit()
    db_session.add(Subscription(podcast_id=pod.id))
    db_session.commit()
    db_session.refresh(pod)

    # Add ep-1 and ep-2 at end
    client.post("/api/v1/queue", json={"podcast_id": pod.id, "episode_guid": "ep-1", "episode_title": "Ep 1"})
    client.post("/api/v1/queue", json={"podcast_id": pod.id, "episode_guid": "ep-2", "episode_title": "Ep 2"})

    # Play Next ep-3 right after currently playing ep-1
    r3 = client.post("/api/v1/queue", json={
        "podcast_id": pod.id,
        "episode_guid": "ep-3",
        "episode_title": "Ep 3",
        "play_next": True,
        "insert_after_guid": "ep-1",
    })
    assert r3.status_code == 201
    q = client.get("/api/v1/queue").json()
    assert [x["episode_guid"] for x in q] == ["ep-1", "ep-3", "ep-2"]

    # Play Next on already-queued ep-2 moves it after ep-1 without duplicating
    client.post("/api/v1/queue", json={
        "podcast_id": pod.id,
        "episode_guid": "ep-2",
        "episode_title": "Ep 2",
        "play_next": True,
        "insert_after_guid": "ep-1",
    })
    q = client.get("/api/v1/queue").json()
    assert [x["episode_guid"] for x in q] == ["ep-1", "ep-2", "ep-3"]

    # Reorder by episode_guids
    reord = client.patch("/api/v1/queue/reorder", json={"episode_guids": ["ep-3", "ep-1", "ep-2"]})
    assert reord.status_code == 200
    assert [x["episode_guid"] for x in reord.json()] == ["ep-3", "ep-1", "ep-2"]

    # Delete by guid
    del_res = client.delete("/api/v1/queue/by-guid/ep-1")
    assert del_res.status_code == 200
    assert [x["episode_guid"] for x in client.get("/api/v1/queue").json()] == ["ep-3", "ep-2"]

    # Skip ep-3 -> auto-pruned from queue
    skip_res = client.post(f"/api/v1/podcasts/{pod.id}/episodes/ep-3/toggle-skip")
    assert skip_res.status_code == 200
    assert [x["episode_guid"] for x in client.get("/api/v1/queue").json()] == ["ep-2"]

    # Sync push with stale queue still containing skipped ep-3 must NOT resurrect ep-3; empty queue [] clears queue
    push_res = client.post("/api/v1/sync/push", json={
        "device_id": "test-ios",
        "journal_entries": [],
        "queue_items": [
            {"podcast_id": pod.id, "episode_guid": "ep-3", "episode_title": "Ep 3"},
            {"podcast_id": pod.id, "episode_guid": "ep-2", "episode_title": "Ep 2"},
        ],
    })
    assert push_res.status_code == 200
    assert [x["episode_guid"] for x in client.get("/api/v1/queue").json()] == ["ep-2"]

    # Explicit empty list [] clears queue on sync push
    clear_push = client.post("/api/v1/sync/push", json={
        "device_id": "test-ios",
        "journal_entries": [],
        "queue_items": [],
    })
    assert clear_push.status_code == 200
    assert client.get("/api/v1/queue").json() == []


def test_unsubscribed_browse_and_lazy_ensure(client, db_session, monkeypatch):
    feed_parser.FEED_CACHE.clear()
    sample_xml = b"""<?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0">
      <channel>
        <title>Unsub Show</title>
        <description>Great indie show</description>
        <link>https://unsub.example.com</link>
        <item>
          <title>Ep 2</title>
          <guid>u-2</guid>
          <link>https://unsub.example.com/ep2</link>
          <enclosure url="https://unsub.example.com/ep2.mp3" type="audio/mpeg" />
        </item>
        <item>
          <title>Ep 1</title>
          <guid>u-1</guid>
          <link>https://unsub.example.com/ep1</link>
          <enclosure url="https://unsub.example.com/ep1.mp3" type="audio/mpeg" />
        </item>
      </channel>
    </rss>"""

    class MockResp:
        content = sample_xml
        status_code = 200
        def raise_for_status(self): pass

    import requests
    monkeypatch.setattr(requests, "get", lambda *a, **kw: MockResp())

    # 1. Browse read-only -> does NOT create a DB row!
    b_res = client.post("/api/v1/podcasts/browse", json={"feed_url": "https://unsub.example.com/feed.xml"})
    assert b_res.status_code == 200
    b_data = b_res.json()
    assert b_data["podcast_id"] is None
    assert b_data["subscribed"] is False
    assert b_data["title"] == "Unsub Show"
    assert b_data["website_url"] == "https://unsub.example.com"
    assert len(b_data["episodes"]) == 2
    assert db_session.query(Podcast).count() == 0

    # 2. Lazy ensure creates subscribed=False row
    e_res = client.post("/api/v1/podcasts/ensure", json={
        "feed_url": "https://unsub.example.com/feed.xml",
        "title": "Unsub Show",
    })
    assert e_res.status_code == 200
    pod_id = e_res.json()["id"]
    assert e_res.json()["subscribed"] is False
    assert db_session.query(Podcast).count() == 1

    # 3. Save progress on unsubscribed episode -> appears in sync/pull referenced_podcasts (not subscriptions!)
    client.put("/api/v1/progress", json={
        "podcast_id": pod_id,
        "episode_guid": "u-1",
        "progress_secs": 300,
        "duration_secs": 1200,
    })

    # Re-browsing now cross-references progress and podcast_id!
    b_res2 = client.post("/api/v1/podcasts/browse", json={"feed_url": "https://unsub.example.com/feed.xml"})
    assert b_res2.json()["podcast_id"] == pod_id
    ep1 = next(ep for ep in b_res2.json()["episodes"] if ep["guid"] == "u-1")
    assert ep1["progress_secs"] == 300

    pull = client.get("/api/v1/sync/pull").json()
    assert pull["subscriptions"] == []
    assert len(pull["referenced_podcasts"]) == 1
    assert pull["referenced_podcasts"][0]["id"] == pod_id
    assert pull["referenced_podcasts"][0]["subscribed"] is False
    assert len(pull["episode_progress"]) == 1
    assert pull["episode_progress"][0]["progress_secs"] == 300


def test_share_links_resolution(client, db_session, monkeypatch):
    share_service._APPLE_EPISODE_CACHE.clear()
    feed_parser.FEED_CACHE.clear()

    # Create an Acast-hosted podcast
    acast_pod = Podcast(
        title="Floodcast",
        feed_url="https://feeds.acast.com/public/shows/floodcast",
        website_url="https://shows.acast.com/floodcast",
    )
    db_session.add(acast_pod)
    db_session.commit()
    db_session.add(Subscription(podcast_id=acast_pod.id))
    db_session.commit()
    db_session.refresh(acast_pod)

    # Mock PodcastIndex + Apple Lookup
    monkeypatch.setattr(
        share_service,
        "get_podcast_by_feed_url",
        lambda url: {"itunesId": 1031521942, "link": "https://shows.acast.com/floodcast"},
    )

    class MockAppleLookup:
        ok = True
        def json(self):
            return {
                "results": [
                    {"wrapperType": "track", "collectionId": 1031521942},
                    {
                        "wrapperType": "podcastEpisode",
                        "episodeGuid": "ep-guid-100",
                        "trackId": 1000654321,
                        "trackName": "S10E01 - Test",
                        "trackViewUrl": "https://podcasts.apple.com/podcast/id1031521942?i=1000654321",
                    },
                ]
            }

    import requests
    monkeypatch.setattr(requests, "get", lambda *a, **kw: MockAppleLookup())

    # 1. Episode share with matching Apple episode + Acast episode link (deduplicated against webpage!)
    res_ep = client.post("/api/v1/share/resolve", json={
        "podcast_id": acast_pod.id,
        "episode_guid": "ep-guid-100",
        "episode_title": "S10E01 - Test",
        "episode_link": "https://shows.acast.com/floodcast/episodes/s10e01-test",
    })
    assert res_ep.status_code == 200
    data = res_ep.json()
    assert data["target_type"] == "episode"
    services = {item["service"]: item for item in data["links"]}
    assert services["apple_podcasts"]["url"] == "https://podcasts.apple.com/podcast/id1031521942?i=1000654321"
    assert services["apple_podcasts"]["label"] == "Apple Podcasts"
    assert services["apple_podcasts"]["is_episode_specific"] is True
    assert services["acast"]["url"] == "https://shows.acast.com/floodcast/episodes/s10e01-test"
    # Webpage should be deduplicated because it's identical to the Acast URL!
    assert "webpage" not in services
    assert services["rss"]["url"] == "https://feeds.acast.com/public/shows/floodcast"

    # Verify itunes_id got cached on Podcast DB row
    db_session.refresh(acast_pod)
    assert acast_pod.itunes_id == "1031521942"

    # 2. Older episode NOT found in Apple Lookup -> falls back to Apple Podcasts (Show)
    res_old = client.post("/api/v1/share/resolve", json={
        "podcast_id": acast_pod.id,
        "episode_guid": "very-old-guid",
        "episode_title": "S01E01 - Pilot",
        "episode_link": "https://shows.acast.com/floodcast/episodes/pilot",
    })
    assert res_old.status_code == 200
    old_services = {item["service"]: item for item in res_old.json()["links"]}
    assert old_services["apple_podcasts"]["label"] == "Apple Podcasts (Show)"
    assert old_services["apple_podcasts"]["url"] == "https://podcasts.apple.com/podcast/id1031521942"
    assert old_services["apple_podcasts"]["is_episode_specific"] is False

    # 3. Non-Acast show hides Acast and shows Original Webpage
    other_pod = Podcast(
        title="Indie Pod",
        feed_url="https://indie.example.org/rss.xml",
        website_url="https://indie.example.org",
        itunes_id="999888777",
    )
    db_session.add(other_pod)
    db_session.commit()
    res_other = client.post("/api/v1/share/resolve", json={"podcast_id": other_pod.id})
    assert res_other.status_code == 200
    other_services = {item["service"]: item for item in res_other.json()["links"]}
    assert "acast" not in other_services
    assert other_services["apple_podcasts"]["url"] == "https://podcasts.apple.com/podcast/id999888777"
    assert other_services["webpage"]["url"] == "https://indie.example.org"
    assert other_services["rss"]["url"] == "https://indie.example.org/rss.xml"
