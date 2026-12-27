from sqlalchemy import Column, Integer, Float, String, Boolean, DateTime, ForeignKey, Text
from sqlalchemy.orm import relationship
from datetime import datetime
from .database import Base

class Podcast(Base):
    __tablename__ = "podcasts"
    id = Column(Integer, primary_key=True, index=True)
    title = Column(String, index=True)
    feed_url = Column(String, unique=True, index=True)
    artwork_url = Column(String, nullable=True)
    abs_id = Column(String, unique=True, nullable=True)  # Kept for backward compatibility, deprecated
    itunes_id = Column(String, nullable=True, index=True)
    website_url = Column(String, nullable=True)
    created_at = Column(DateTime, default=datetime.utcnow)

    subscription = relationship(
        "Subscription",
        back_populates="podcast",
        uselist=False,
        cascade="all, delete-orphan",
    )
    history = relationship("PlayHistory", back_populates="podcast", passive_deletes=True)
    new_episodes = relationship("NewEpisode", back_populates="podcast", cascade="all, delete-orphan")
    queue_items = relationship("QueueItem", back_populates="podcast", cascade="all, delete-orphan")
    progress_items = relationship("EpisodeProgress", back_populates="podcast", cascade="all, delete-orphan")

    @property
    def subscribed(self) -> bool:
        return self.subscription is not None

    @property
    def sync_order(self) -> str:
        return self.subscription.sync_order if self.subscription else "oldest_first"

    @property
    def sync_limit(self) -> int:
        return self.subscription.sync_limit if self.subscription else 5

    @property
    def sync_start_after_guid(self) -> str | None:
        return self.subscription.sync_start_after_guid if self.subscription else None

    @property
    def subscribed_at(self):
        return self.subscription.subscribed_at if self.subscription else None


class Subscription(Base):
    __tablename__ = "subscriptions"
    id = Column(Integer, primary_key=True, index=True)
    podcast_id = Column(Integer, ForeignKey("podcasts.id", ondelete="CASCADE"), unique=True, index=True, nullable=False)
    sync_order = Column(String, default="oldest_first", nullable=False)   # "oldest_first" or "newest_first"
    sync_limit = Column(Integer, default=5, nullable=False)               # Number of episodes to keep in feed
    sync_start_after_guid = Column(String, nullable=True)                 # Episode GUID to start syncing after
    subscribed_at = Column(DateTime, default=datetime.utcnow, nullable=False)
    updated_at = Column(DateTime, default=datetime.utcnow, onupdate=datetime.utcnow, nullable=False)

    podcast = relationship("Podcast", back_populates="subscription")

class PlayHistory(Base):
    __tablename__ = "play_history"
    id = Column(Integer, primary_key=True, index=True)
    podcast_id = Column(Integer, ForeignKey("podcasts.id"))
    episode_guid = Column(String, index=True)
    episode_title = Column(String, nullable=True)
    played_at = Column(DateTime, default=datetime.utcnow)
    is_skipped = Column(Boolean, default=False)
    
    # Enriched listening journal fields
    completion_type = Column(String, default="finished")  # "finished", "skipped", "abandoned"
    episode_duration_secs = Column(Integer, nullable=True)
    time_listened_secs = Column(Integer, nullable=True)
    rating = Column(Integer, nullable=True)                # 1-5 stars
    personal_note = Column(Text, nullable=True)
    created_at = Column(DateTime, default=datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.utcnow, onupdate=datetime.utcnow)

    podcast = relationship("Podcast", back_populates="history")
    bookmarks = relationship("ChapterBookmark", back_populates="journal_entry", cascade="all, delete-orphan")

# Alias for domain clarity
ListeningJournal = PlayHistory

class ChapterBookmark(Base):
    __tablename__ = "chapter_bookmarks"
    id = Column(Integer, primary_key=True, index=True)
    journal_entry_id = Column(Integer, ForeignKey("play_history.id"), index=True)
    timestamp_secs = Column(Integer, nullable=False)
    label = Column(String, nullable=False)
    created_at = Column(DateTime, default=datetime.utcnow)

    journal_entry = relationship("PlayHistory", back_populates="bookmarks")

class NewEpisode(Base):
    __tablename__ = "new_episodes"
    id = Column(Integer, primary_key=True, index=True)
    podcast_id = Column(Integer, ForeignKey("podcasts.id"), index=True)
    episode_guid = Column(String, index=True)
    title = Column(String)
    description = Column(Text, nullable=True)
    enclosure_url = Column(String, nullable=True)
    duration_secs = Column(Integer, nullable=True)
    pub_date = Column(DateTime, nullable=True)
    is_dismissed = Column(Boolean, default=False, index=True)
    is_queued = Column(Boolean, default=False, index=True)
    discovered_at = Column(DateTime, default=datetime.utcnow)

    podcast = relationship("Podcast", back_populates="new_episodes")

class QueueItem(Base):
    __tablename__ = "queue_items"
    id = Column(Integer, primary_key=True, index=True)
    podcast_id = Column(Integer, ForeignKey("podcasts.id"), index=True)
    episode_guid = Column(String, index=True)
    episode_title = Column(String)
    enclosure_url = Column(String, nullable=True)
    duration_secs = Column(Integer, nullable=True)
    position = Column(Integer, default=0, index=True)
    progress_secs = Column(Integer, default=0)
    added_at = Column(DateTime, default=datetime.utcnow)

    podcast = relationship("Podcast", back_populates="queue_items")

class EpisodeProgress(Base):
    __tablename__ = "episode_progress"
    id = Column(Integer, primary_key=True, index=True)
    podcast_id = Column(Integer, ForeignKey("podcasts.id", ondelete="CASCADE"), index=True, nullable=False)
    episode_guid = Column(String, index=True, nullable=False)
    progress_secs = Column(Integer, default=0, nullable=False)
    duration_secs = Column(Integer, nullable=True)
    updated_at = Column(DateTime, default=datetime.utcnow, onupdate=datetime.utcnow)

    podcast = relationship("Podcast", back_populates="progress_items")

class DeviceSync(Base):
    __tablename__ = "device_syncs"
    id = Column(Integer, primary_key=True, index=True)
    device_id = Column(String, unique=True, index=True)
    device_name = Column(String, nullable=True)
    last_sync_at = Column(DateTime, default=datetime.utcnow)
    sync_token = Column(String, nullable=True)

class AppSetting(Base):
    __tablename__ = "app_settings"
    key = Column(String, primary_key=True, index=True)
    value = Column(String)

class SyncLog(Base):
    __tablename__ = "sync_logs"
    id = Column(Integer, primary_key=True, index=True)
    started_at = Column(DateTime, default=datetime.utcnow)
    finished_at = Column(DateTime, nullable=True)
    status = Column(String, default="running") # "running", "success", "error"
    details = Column(Text, nullable=True)      # Detailed text log of what happened

class SystemLog(Base):
    __tablename__ = "system_logs"
    id = Column(Integer, primary_key=True, index=True)
    timestamp = Column(DateTime, default=datetime.utcnow, index=True)
    level = Column(String, default="INFO", index=True)      # DEBUG, INFO, WARN, ERROR
    source = Column(String, default="System", index=True)   # Webhook, Sync, Feed, ABS, Auth, Discover, System
    message = Column(String)
    details = Column(Text, nullable=True)                  # JSON payload, traceback, or raw text

class Playlist(Base):
    __tablename__ = "playlists"
    id = Column(Integer, primary_key=True, index=True)
    uuid = Column(String(36), unique=True, index=True, nullable=False)
    title = Column(String, nullable=False)
    description = Column(Text, nullable=True)
    is_smart = Column(Boolean, default=False)
    smart_rules = Column(Text, nullable=True)  # JSON formatted rules
    auto_remove_finished = Column(Boolean, default=False)
    last_played_episode_guid = Column(String, nullable=True)
    last_played_position_secs = Column(Integer, default=0)
    created_at = Column(DateTime, default=datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.utcnow, onupdate=datetime.utcnow)

    episodes = relationship("PlaylistEpisode", back_populates="playlist", cascade="all, delete-orphan", order_by="PlaylistEpisode.position")

class PlaylistEpisode(Base):
    __tablename__ = "playlist_episodes"
    id = Column(Integer, primary_key=True, index=True)
    playlist_id = Column(Integer, ForeignKey("playlists.id", ondelete="CASCADE"), index=True, nullable=False)
    episode_guid = Column(String, index=True, nullable=False)
    episode_title = Column(String, nullable=False)
    podcast_id = Column(Integer, ForeignKey("podcasts.id"), nullable=True)
    podcast_title = Column(String, nullable=False)
    podcast_artwork_url = Column(String, nullable=True)
    enclosure_url = Column(String, nullable=True)
    duration_secs = Column(Integer, nullable=True)
    position = Column(Integer, default=0, index=True)
    is_completed = Column(Boolean, default=False)
    added_at = Column(DateTime, default=datetime.utcnow)

    playlist = relationship("Playlist", back_populates="episodes")


class PlaybackSession(Base):
    __tablename__ = "playback_sessions"
    id = Column(Integer, primary_key=True, index=True)
    session_key = Column(String, unique=True, index=True, default="primary", nullable=False)
    device_id = Column(String, index=True, nullable=False)
    device_name = Column(String, nullable=False)
    device_platform = Column(String, default="ios", nullable=False)  # "ios", "ipados", "macos", "web"
    podcast_id = Column(Integer, nullable=True)
    podcast_title = Column(String, nullable=False)
    podcast_artwork_url = Column(String, nullable=True)
    feed_url = Column(String, nullable=True)
    episode_guid = Column(String, index=True, nullable=False)
    episode_title = Column(String, nullable=False)
    enclosure_url = Column(String, nullable=False)
    episode_link = Column(String, nullable=True)
    position_secs = Column(Float, default=0.0, nullable=False)
    duration_secs = Column(Integer, nullable=True)
    playback_rate = Column(Float, default=1.0, nullable=False)
    is_playing = Column(Boolean, default=False, nullable=False)
    playback_source = Column(String, default="standalone", nullable=False)
    updated_at = Column(DateTime, default=datetime.utcnow, nullable=False)

