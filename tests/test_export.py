from app.models import (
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


def test_sync_export_full_backup_payload(client, db_session):
    pod = Podcast(title="Export Pod", feed_url="https://example.com/export.xml", artwork_url="https://example.com/art.png")
    db_session.add(pod)
    db_session.commit()
    db_session.add(Subscription(podcast_id=pod.id, sync_order="newest_first"))
    db_session.commit()

    entry = PlayHistory(
        podcast_id=pod.id,
        episode_guid="ep-1",
        episode_title="Episode One",
        completion_type="finished",
        rating=5,
        personal_note="Great episode",
        time_listened_secs=1800,
        episode_duration_secs=1800,
    )
    db_session.add(entry)
    db_session.commit()
    db_session.add(ChapterBookmark(journal_entry_id=entry.id, timestamp_secs=320, label="Key insight"))
    db_session.add(EpisodeProgress(podcast_id=pod.id, episode_guid="ep-2", progress_secs=450, duration_secs=2400))
    db_session.add(QueueItem(podcast_id=pod.id, episode_guid="ep-2", episode_title="Episode Two", enclosure_url="https://example.com/2.mp3", position=0, progress_secs=450))
    db_session.add(NewEpisode(podcast_id=pod.id, episode_guid="ep-old", title="Old Ep", is_dismissed=True))

    pl = Playlist(uuid="pl-export-1", title="Commute")
    db_session.add(pl)
    db_session.commit()
    db_session.add(PlaylistEpisode(playlist_id=pl.id, episode_guid="ep-2", episode_title="Episode Two", podcast_id=pod.id, podcast_title=pod.title, position=0))
    db_session.commit()

    res = client.get("/api/v1/sync/export")
    assert res.status_code == 200
    data = res.json()
    assert data["format"] == "polar-backup"
    assert data["version"] == 1
    assert len(data["podcasts"]) == 1
    assert data["podcasts"][0]["subscribed"] is True
    assert data["podcasts"][0]["listened_count"] == 1
    assert len(data["journal_entries"]) == 1
    assert data["journal_entries"][0]["bookmarks"][0]["label"] == "Key insight"
    assert len(data["episode_progress"]) == 1
    assert data["episode_progress"][0]["progress_secs"] == 450.0
    assert len(data["queue_items"]) == 1
    assert len(data["playlists"]) == 1
    assert len(data["playlists"][0]["episodes"]) == 1
    assert len(data["dismissed_episodes"]) == 1
