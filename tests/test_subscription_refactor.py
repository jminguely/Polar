import sqlite3
from datetime import datetime
from sqlalchemy import create_engine, text

from app import database
from app.models import (
    AppSetting,
    ChapterBookmark,
    EpisodeProgress,
    NewEpisode,
    PlayHistory,
    Playlist,
    PlaylistEpisode,
    Podcast,
    QueueItem,
    Subscription,
)
from app.services import feed_parser


def test_remove_subscription_preserves_history_progress_queue_playlists_and_purges_inbox(client, db_session):
    # 1. Subscribe to a podcast with custom sync settings
    create_res = client.post("/api/v1/podcasts", json={
        "title": "Deep Dive",
        "feed_url": "https://example.com/deep.xml",
        "itunes_id": "123456789",
        "sync_order": "newest_first",
        "sync_limit": 12,
        "sync_start_after_guid": "ep-start",
    })
    assert create_res.status_code == 201
    pod_id = create_res.json()["id"]
    assert create_res.json()["subscribed"] is True

    # Seed history + bookmark, inbox item, queue item, progress, and playlist episode
    hist = PlayHistory(
        podcast_id=pod_id,
        episode_guid="ep-1",
        episode_title="Episode 1",
        is_skipped=False,
        completion_type="finished",
        episode_duration_secs=3600,
        time_listened_secs=3600,
        rating=5,
        personal_note="Great episode",
    )
    db_session.add(hist)
    db_session.commit()
    db_session.refresh(hist)

    db_session.add(ChapterBookmark(journal_entry_id=hist.id, timestamp_secs=120, label="Intro"))
    db_session.add(NewEpisode(podcast_id=pod_id, episode_guid="ep-new", title="New Unread Ep"))
    db_session.add(QueueItem(podcast_id=pod_id, episode_guid="ep-q", episode_title="Queued Ep", position=0))
    db_session.add(EpisodeProgress(podcast_id=pod_id, episode_guid="ep-q", progress_secs=300, duration_secs=1800))
    pl = Playlist(uuid="pl-test-1", title="Favorites")
    db_session.add(pl)
    db_session.commit()
    db_session.add(PlaylistEpisode(
        playlist_id=pl.id,
        episode_guid="ep-1",
        episode_title="Episode 1",
        podcast_id=pod_id,
        podcast_title="Deep Dive",
    ))
    db_session.commit()

    # 2. Remove via DELETE ?hard=true (must still preserve history & stats!)
    del_res = client.delete(f"/api/v1/podcasts/{pod_id}?hard=true")
    assert del_res.status_code == 200

    # Subscription row is deleted, NewEpisode inbox is purged
    assert db_session.query(Subscription).filter(Subscription.podcast_id == pod_id).first() is None
    assert db_session.query(NewEpisode).filter(NewEpisode.podcast_id == pod_id).count() == 0

    # Podcast, PlayHistory, ChapterBookmark, QueueItem, EpisodeProgress, PlaylistEpisode remain intact
    assert db_session.query(Podcast).filter(Podcast.id == pod_id).first() is not None
    assert db_session.query(PlayHistory).filter(PlayHistory.podcast_id == pod_id).count() == 1
    assert db_session.query(ChapterBookmark).filter(ChapterBookmark.journal_entry_id == hist.id).count() == 1
    assert db_session.query(QueueItem).filter(QueueItem.podcast_id == pod_id).count() == 1
    assert db_session.query(EpisodeProgress).filter(EpisodeProgress.podcast_id == pod_id).count() == 1
    assert db_session.query(PlaylistEpisode).filter(PlaylistEpisode.podcast_id == pod_id).count() == 1

    # 3. Hidden from GET /api/v1/podcasts (defaults to subscribed_only=True), visible with subscribed_only=false
    assert client.get("/api/v1/podcasts").json() == []
    all_pods = client.get("/api/v1/podcasts?subscribed_only=false").json()
    assert len(all_pods) == 1
    assert all_pods[0]["id"] == pod_id
    assert all_pods[0]["subscribed"] is False
    assert all_pods[0]["listened_count"] == 1

    # 4. Hidden from Web UI Subscriptions page, no "Archived / Unsubscribed" section, detail page still reachable
    idx_res = client.get("/")
    assert idx_res.status_code == 200
    assert "Deep Dive" not in idx_res.text
    assert "Archived / Unsubscribed" not in idx_res.text

    detail_res = client.get(f"/podcast/{pod_id}")
    assert detail_res.status_code == 200
    assert "Deep Dive" in detail_res.text
    assert "Not Subscribed" in detail_res.text

    # 5. Proxy feed returns 404 when not subscribed
    feed_res = client.get(f"/feed/{pod_id}")
    assert feed_res.status_code == 404


def test_resubscribe_by_feed_url_and_itunes_id_restores_history_with_fresh_defaults(client, db_session):
    # Configure custom app defaults
    db_session.add(AppSetting(key="default_sync_order", value="newest_first"))
    db_session.add(AppSetting(key="default_sync_limit", value="7"))
    db_session.commit()

    # Subscribe with non-default settings
    res = client.post("/api/v1/podcasts", json={
        "title": "History Show",
        "feed_url": "https://old.example.com/rss.xml",
        "itunes_id": "987654321",
        "sync_order": "oldest_first",
        "sync_limit": 20,
        "sync_start_after_guid": "old-guid",
    })
    assert res.status_code == 201
    pod_id = res.json()["id"]

    # Record history
    db_session.add(PlayHistory(podcast_id=pod_id, episode_guid="ep-1", episode_title="Ep 1"))
    db_session.commit()

    # Remove subscription
    assert client.delete(f"/api/v1/podcasts/{pod_id}").status_code == 200

    # Re-add with a NEW feed URL but the SAME itunes_id
    resub = client.post("/api/v1/podcasts", json={
        "title": "History Show",
        "feed_url": "https://new.example.com/rss.xml",
        "itunes_id": "987654321",
    })
    assert resub.status_code == 201
    data = resub.json()

    # Reconnected to the exact same Podcast row & history
    assert data["id"] == pod_id
    assert data["subscribed"] is True
    assert data["feed_url"] == "https://new.example.com/rss.xml"
    assert data["listened_count"] == 1

    # Fresh app default sync settings (previous custom rules were not carried over)
    assert data["sync_order"] == "newest_first"
    assert data["sync_limit"] == 7
    assert data["sync_start_after_guid"] is None


def test_discover_add_subscribes_immediately_and_reconnects_removed_podcast(client, db_session):
    # First add from Discover -> subscribed immediately
    res = client.post(
        "/discover/add",
        data={
            "title": "Discover Show",
            "feed_url": "https://example.com/discover-show.xml",
            "artwork_url": "https://example.com/art.jpg",
            "itunes_id": "555666",
        },
        follow_redirects=False,
    )
    assert res.status_code == 303
    pod = db_session.query(Podcast).filter(Podcast.feed_url == "https://example.com/discover-show.xml").first()
    assert pod is not None
    assert pod.subscribed is True

    # Add history, then remove via web toggle
    db_session.add(PlayHistory(podcast_id=pod.id, episode_guid="ep-d1", episode_title="Ep D1"))
    db_session.commit()
    toggle_res = client.post(f"/podcast/{pod.id}/toggle?source=index", follow_redirects=False)
    assert toggle_res.status_code == 303
    db_session.refresh(pod)
    assert pod.subscribed is False

    # Re-add from Discover -> reconnects & subscribes immediately
    res2 = client.post(
        "/discover/add",
        data={
            "title": "Discover Show",
            "feed_url": "https://example.com/discover-show.xml",
            "itunes_id": "555666",
        },
        follow_redirects=False,
    )
    assert res2.status_code == 303
    db_session.refresh(pod)
    assert pod.subscribed is True
    assert db_session.query(PlayHistory).filter(PlayHistory.podcast_id == pod.id).count() == 1


def test_stats_include_removed_with_history_and_exclude_removed_without_history(client, db_session, monkeypatch):
    # 1. Active podcast (0 plays)
    active_pod = Podcast(title="Active Show", feed_url="https://example.com/active.xml")
    db_session.add(active_pod)
    db_session.commit()
    db_session.add(Subscription(podcast_id=active_pod.id))

    # 2. Removed podcast WITH history
    removed_with_hist = Podcast(title="Former Favorite", feed_url="https://example.com/former.xml")
    db_session.add(removed_with_hist)
    db_session.commit()
    db_session.add(PlayHistory(
        podcast_id=removed_with_hist.id,
        episode_guid="ep-f1",
        episode_title="Former Ep 1",
        episode_duration_secs=3600,
        time_listened_secs=3600,
        is_skipped=False,
        completion_type="finished",
    ))

    # 3. Removed / ensured podcast WITHOUT history
    removed_no_hist = Podcast(title="Browsed Only", feed_url="https://example.com/browsed.xml")
    db_session.add(removed_no_hist)
    db_session.commit()

    # Overview: counts Active Show + Former Favorite = 2 (excludes Browsed Only)
    overview = client.get("/api/v1/stats/overview").json()
    assert overview["total_podcasts_tracked"] == 2
    assert overview["total_episodes_listened"] == 1

    # By-podcast: includes Active Show + Former Favorite, excludes Browsed Only
    by_pod = client.get("/api/v1/stats/by-podcast").json()
    titles = {p["title"] for p in by_pod}
    assert titles == {"Active Show", "Former Favorite"}

    # Completion rates: active subscriptions only
    monkeypatch.setattr(feed_parser, "fetch_feed_episodes", lambda url: ([{"guid": "ep-1"}], None))
    comp = client.get("/api/v1/stats/completion-rates").json()
    assert [c["title"] for c in comp] == ["Active Show"]


def test_legacy_sqlite_migration_backfills_subscriptions_idempotently(tmp_path, monkeypatch):
    db_file = tmp_path / "legacy.db"
    conn = sqlite3.connect(db_file)
    conn.execute("""
        CREATE TABLE podcasts (
            id INTEGER PRIMARY KEY,
            title VARCHAR,
            feed_url VARCHAR UNIQUE,
            artwork_url VARCHAR,
            abs_id VARCHAR,
            itunes_id VARCHAR,
            website_url VARCHAR,
            subscribed BOOLEAN,
            created_at DATETIME,
            sync_order VARCHAR,
            sync_limit INTEGER,
            sync_start_after_guid VARCHAR
        )
    """)
    conn.execute("""
        INSERT INTO podcasts (id, title, feed_url, subscribed, sync_order, sync_limit, sync_start_after_guid)
        VALUES
            (1, 'Subbed Show', 'https://example.com/sub.xml', 1, 'newest_first', 8, 'guid-42'),
            (2, 'Archived Show', 'https://example.com/arch.xml', 0, 'oldest_first', 5, NULL)
    """)
    conn.commit()
    conn.close()

    test_engine = create_engine(f"sqlite:///{db_file}", connect_args={"check_same_thread": False})
    monkeypatch.setattr(database, "engine", test_engine)

    # First run: migrates podcast 1 into subscriptions, ignores podcast 2
    database.init_db()

    with test_engine.connect() as c:
        subs = c.execute(text("SELECT podcast_id, sync_order, sync_limit, sync_start_after_guid FROM subscriptions")).fetchall()
        assert len(subs) == 1
        assert subs[0] == (1, "newest_first", 8, "guid-42")

        # Simulate user unsubscribing podcast 1 later
        c.execute(text("DELETE FROM subscriptions WHERE podcast_id = 1"))
        c.commit()

    # Second run of init_db(): must NOT re-subscribe podcast 1!
    database.init_db()
    with test_engine.connect() as c:
        subs_after = c.execute(text("SELECT podcast_id FROM subscriptions")).fetchall()
        assert subs_after == []
