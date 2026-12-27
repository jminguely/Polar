from datetime import datetime, timedelta
from app.models import EpisodeProgress, PlaybackSession, Podcast, Subscription


def test_playback_session_upsert_extrapolation_and_progress_mirror(client, db_session):
    pod = Podcast(title="Design Matters", feed_url="https://example.com/dm.xml")
    db_session.add(pod)
    db_session.commit()
    db_session.add(Subscription(podcast_id=pod.id))
    db_session.commit()
    db_session.refresh(pod)

    # Initially empty
    empty = client.get("/api/v1/playback/session")
    assert empty.status_code == 200
    assert empty.json()["session"] is None

    # Mac publishes active playback
    res = client.put("/api/v1/playback/session", json={
        "device_id": "mac-1111",
        "device_name": "MacBook Pro",
        "device_platform": "macos",
        "podcast_id": pod.id,
        "podcast_title": pod.title,
        "podcast_artwork_url": "https://example.com/art.png",
        "feed_url": pod.feed_url,
        "episode_guid": "ep-44",
        "episode_title": "Ep. 44: Borderless Surfaces",
        "enclosure_url": "https://example.com/ep44.mp3",
        "position_secs": 320.5,
        "duration_secs": 1800,
        "playback_rate": 1.5,
        "is_playing": True,
        "playback_source": "queue",
        "force": True,
    })
    assert res.status_code == 200
    body = res.json()
    assert body["superseded"] is False
    assert body["session"]["device_id"] == "mac-1111"
    assert body["session"]["device_platform"] == "macos"
    assert body["session"]["is_playing"] is True
    assert body["session"]["playback_source"] == "queue"

    # Progress should also be mirrored into EpisodeProgress
    prog = db_session.query(EpisodeProgress).filter(
        EpisodeProgress.podcast_id == pod.id,
        EpisodeProgress.episode_guid == "ep-44",
    ).first()
    assert prog is not None
    assert prog.progress_secs == 320

    # Simulate 10 seconds elapsed at 1.5x speed -> live_position_secs should extrapolate by +15s
    stored = db_session.query(PlaybackSession).first()
    stored.updated_at = datetime.utcnow() - timedelta(seconds=10)
    db_session.commit()

    fetched = client.get("/api/v1/playback/session").json()["session"]
    assert 334.0 <= fetched["live_position_secs"] <= 338.0


def test_playback_handoff_and_superseded_heartbeat(client, db_session):
    pod = Podcast(title="Tech Pod", feed_url="https://example.com/tech.xml")
    db_session.add(pod)
    db_session.commit()
    db_session.refresh(pod)

    # 1. Mac is actively playing
    client.put("/api/v1/playback/session", json={
        "device_id": "mac-aaa",
        "device_name": "Mac Studio",
        "device_platform": "macos",
        "podcast_id": pod.id,
        "podcast_title": pod.title,
        "episode_guid": "ep-99",
        "episode_title": "Episode 99",
        "enclosure_url": "https://example.com/ep99.mp3",
        "position_secs": 600.0,
        "duration_secs": 2400,
        "playback_rate": 1.0,
        "is_playing": True,
        "force": True,
    })

    # 2. iPhone clicks "Listen Here" -> atomic handoff
    handoff = client.post("/api/v1/playback/handoff", json={
        "device_id": "ios-bbb",
        "device_name": "iPhone",
        "device_platform": "ios",
    })
    assert handoff.status_code == 200
    h_data = handoff.json()
    assert h_data["superseded"] is False
    assert h_data["session"]["device_id"] == "ios-bbb"
    assert h_data["session"]["device_name"] == "iPhone"
    assert h_data["session"]["is_playing"] is True
    assert h_data["session"]["position_secs"] >= 600.0

    # 3. Mac sends a passive heartbeat (force=False) -> gets superseded=True, does NOT clobber iPhone
    stale = client.put("/api/v1/playback/session", json={
        "device_id": "mac-aaa",
        "device_name": "Mac Studio",
        "device_platform": "macos",
        "podcast_id": pod.id,
        "podcast_title": pod.title,
        "episode_guid": "ep-99",
        "episode_title": "Episode 99",
        "enclosure_url": "https://example.com/ep99.mp3",
        "position_secs": 605.0,
        "duration_secs": 2400,
        "playback_rate": 1.0,
        "is_playing": True,
        "force": False,
    })
    assert stale.status_code == 200
    s_data = stale.json()
    assert s_data["superseded"] is True
    assert s_data["session"]["device_id"] == "ios-bbb"

    # 4. Wrong device cannot clear iPhone's active session without force
    wrong_del = client.delete("/api/v1/playback/session?device_id=mac-aaa")
    assert wrong_del.status_code == 200
    assert wrong_del.json()["cleared"] is False
    assert client.get("/api/v1/playback/session").json()["session"] is not None

    # 5. Owning device clears session cleanly
    ok_del = client.delete("/api/v1/playback/session?device_id=ios-bbb")
    assert ok_del.status_code == 200
    assert ok_del.json()["cleared"] is True
    assert client.get("/api/v1/playback/session").json()["session"] is None
