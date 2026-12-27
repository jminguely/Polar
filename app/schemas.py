from pydantic import BaseModel, Field, ConfigDict
from typing import Optional, List, Dict, Any
from datetime import datetime

# --- Podcasts Schemas ---
class PodcastBase(BaseModel):
    title: Optional[str] = None
    feed_url: str
    artwork_url: Optional[str] = None
    sync_order: Optional[str] = "oldest_first"
    sync_limit: Optional[int] = 5
    sync_start_after_guid: Optional[str] = None

class PodcastCreate(PodcastBase):
    itunes_id: Optional[str] = None
    website_url: Optional[str] = None

class PodcastUpdate(BaseModel):
    title: Optional[str] = None
    feed_url: Optional[str] = None
    artwork_url: Optional[str] = None
    sync_order: Optional[str] = None
    sync_limit: Optional[int] = None
    sync_start_after_guid: Optional[str] = None
    subscribed: Optional[bool] = None

class PodcastResponse(PodcastBase):
    id: int
    subscribed: bool
    itunes_id: Optional[str] = None
    website_url: Optional[str] = None
    created_at: Optional[datetime] = None
    listened_count: int = 0

    model_config = ConfigDict(from_attributes=True)

class PodcastEnsureRequest(BaseModel):
    feed_url: str
    title: Optional[str] = None
    artwork_url: Optional[str] = None
    website_url: Optional[str] = None
    itunes_id: Optional[str] = None

class PodcastBrowseRequest(BaseModel):
    feed_url: str

# --- Episode Schemas ---
class EpisodeResponse(BaseModel):
    guid: str
    title: str
    description: Optional[str] = ""
    pub_date: Optional[datetime] = None
    link: Optional[str] = ""
    enclosure_url: Optional[str] = ""
    duration_secs: Optional[int] = None
    played: bool = False
    skipped: bool = False
    completion_type: Optional[str] = None
    played_at: Optional[datetime] = None
    rating: Optional[int] = None
    is_queued: bool = False
    progress_secs: int = 0
    progress_updated_at: Optional[datetime] = None

class EpisodeSkipRequest(BaseModel):
    episode_guid: str
    skipped: Optional[bool] = None  # None = toggle, True = force skip, False = force unskip
    episode_title: Optional[str] = None
    episode_duration_secs: Optional[int] = None

class PodcastBrowseResponse(BaseModel):
    podcast_id: Optional[int] = None
    title: str
    feed_url: str
    artwork_url: Optional[str] = None
    author: Optional[str] = None
    description: Optional[str] = None
    website_url: Optional[str] = None
    itunes_id: Optional[str] = None
    subscribed: bool = False
    sync_order: str = "newest_first"
    listened_count: int = 0
    episodes: List[EpisodeResponse] = []

class NewEpisodeResponse(BaseModel):
    id: int
    podcast_id: int
    podcast_title: Optional[str] = None
    podcast_artwork_url: Optional[str] = None
    episode_guid: str
    title: str
    description: Optional[str] = None
    enclosure_url: Optional[str] = None
    duration_secs: Optional[int] = None
    pub_date: Optional[datetime] = None
    is_dismissed: bool
    is_queued: bool
    discovered_at: Optional[datetime] = None

    model_config = ConfigDict(from_attributes=True)

# --- Journal & Bookmark Schemas ---
class BookmarkBase(BaseModel):
    timestamp_secs: int
    label: str

class BookmarkCreate(BookmarkBase):
    pass

class BookmarkResponse(BookmarkBase):
    id: int
    journal_entry_id: int
    created_at: Optional[datetime] = None

    model_config = ConfigDict(from_attributes=True)

class JournalEntryBase(BaseModel):
    podcast_id: int
    episode_guid: str
    episode_title: Optional[str] = None
    completion_type: Optional[str] = "finished"  # finished, skipped, abandoned
    episode_duration_secs: Optional[int] = None
    time_listened_secs: Optional[int] = None
    rating: Optional[int] = None                  # 1-5
    personal_note: Optional[str] = None
    played_at: Optional[datetime] = None

class JournalEntryCreate(JournalEntryBase):
    pass

class JournalEntryUpdate(BaseModel):
    episode_title: Optional[str] = None
    completion_type: Optional[str] = None
    episode_duration_secs: Optional[int] = None
    time_listened_secs: Optional[int] = None
    rating: Optional[int] = None
    personal_note: Optional[str] = None
    played_at: Optional[datetime] = None

class JournalEntryResponse(JournalEntryBase):
    id: int
    is_skipped: bool = False
    created_at: Optional[datetime] = None
    updated_at: Optional[datetime] = None
    podcast_title: Optional[str] = None
    podcast_artwork_url: Optional[str] = None
    bookmarks: List[BookmarkResponse] = []

    model_config = ConfigDict(from_attributes=True)

# --- Queue Schemas ---
class QueueItemBase(BaseModel):
    podcast_id: int
    episode_guid: str
    episode_title: str
    enclosure_url: Optional[str] = None
    duration_secs: Optional[int] = None

class QueueItemCreate(QueueItemBase):
    position: Optional[int] = None
    progress_secs: Optional[int] = 0
    play_next: bool = False
    insert_after_guid: Optional[str] = None

class QueueItemResponse(QueueItemBase):
    id: int
    position: int
    progress_secs: int
    added_at: Optional[datetime] = None
    podcast_title: Optional[str] = None
    podcast_artwork_url: Optional[str] = None

    model_config = ConfigDict(from_attributes=True)

class QueueProgressUpdate(BaseModel):
    progress_secs: int

class QueueReorderRequest(BaseModel):
    item_ids: Optional[List[int]] = None
    episode_guids: Optional[List[str]] = None

# --- Episode Progress Schemas ---
class EpisodeProgressUpdate(BaseModel):
    podcast_id: int
    episode_guid: str
    progress_secs: int
    duration_secs: Optional[int] = None
    updated_at: Optional[datetime] = None

class EpisodeProgressResponse(BaseModel):
    podcast_id: int
    episode_guid: str
    progress_secs: int
    duration_secs: Optional[int] = None
    updated_at: Optional[datetime] = None

    model_config = ConfigDict(from_attributes=True)

# --- Active Playback Session & Cross-Device Handoff Schemas ---
class PlaybackSessionUpdate(BaseModel):
    device_id: str
    device_name: str
    device_platform: str = "ios"
    podcast_id: Optional[int] = None
    podcast_title: str
    podcast_artwork_url: Optional[str] = None
    feed_url: Optional[str] = None
    episode_guid: str
    episode_title: str
    enclosure_url: str
    episode_link: Optional[str] = None
    position_secs: float = 0.0
    duration_secs: Optional[int] = None
    playback_rate: float = 1.0
    is_playing: bool = False
    playback_source: str = "standalone"
    force: bool = False

class PlaybackHandoffRequest(BaseModel):
    device_id: str
    device_name: str
    device_platform: str = "ios"
    position_secs: Optional[float] = None

class PlaybackSessionData(BaseModel):
    device_id: str
    device_name: str
    device_platform: str
    podcast_id: Optional[int] = None
    podcast_title: str
    podcast_artwork_url: Optional[str] = None
    feed_url: Optional[str] = None
    episode_guid: str
    episode_title: str
    enclosure_url: str
    episode_link: Optional[str] = None
    position_secs: float
    live_position_secs: float
    duration_secs: Optional[int] = None
    playback_rate: float
    is_playing: bool
    playback_source: str
    updated_at: datetime

class PlaybackSessionResponse(BaseModel):
    session: Optional[PlaybackSessionData] = None
    server_now: datetime
    superseded: bool = False

# --- Share Link Schemas ---
class ShareLinksRequest(BaseModel):
    podcast_id: Optional[int] = None
    feed_url: Optional[str] = None
    podcast_title: Optional[str] = None
    episode_guid: Optional[str] = None
    episode_title: Optional[str] = None
    episode_link: Optional[str] = None

class ShareLinkItem(BaseModel):
    service: str
    label: str
    url: str
    is_episode_specific: bool = False

class ShareLinksResponse(BaseModel):
    target_type: str
    title: str
    links: List[ShareLinkItem] = []

# --- Sync Schemas ---
class DeviceRegisterRequest(BaseModel):
    device_id: str
    device_name: Optional[str] = None

class SyncPushRequest(BaseModel):
    device_id: str
    journal_entries: List[JournalEntryCreate] = []
    queue_items: Optional[List[QueueItemCreate]] = None
    episode_progress: Optional[List[EpisodeProgressUpdate]] = None

class SyncPullResponse(BaseModel):
    sync_token: str
    journal_entries: List[JournalEntryResponse] = []
    subscriptions: List[PodcastResponse] = []
    referenced_podcasts: List[PodcastResponse] = []
    queue_items: List[QueueItemResponse] = []
    episode_progress: List[EpisodeProgressResponse] = []

# --- Stats Schemas ---
class StatsOverviewResponse(BaseModel):
    total_episodes_listened: int
    total_episodes_skipped: int
    total_episodes_abandoned: int
    total_hours_listened: float
    total_podcasts_tracked: int
    first_listen_date: Optional[datetime] = None

class PodcastStatsResponse(BaseModel):
    podcast_id: int
    title: str
    artwork_url: Optional[str] = None
    listened_count: int
    skipped_count: int
    hours_listened: float
    average_rating: Optional[float] = None

class HeatmapCell(BaseModel):
    day_of_week: int  # 0=Monday, 6=Sunday
    hour_of_day: int  # 0..23
    listen_count: int

class TopPodcastResponse(BaseModel):
    podcast_id: int
    title: str
    artwork_url: Optional[str] = None
    listened_count: int
    hours_listened: float

class CompletionRateResponse(BaseModel):
    podcast_id: int
    title: str
    artwork_url: Optional[str] = None
    total_feed_episodes: int
    listened_episodes: int
    completion_rate_pct: float

# --- Playlist Schemas ---
class PlaylistEpisodeBase(BaseModel):
    episode_guid: str
    episode_title: str
    podcast_id: Optional[int] = None
    podcast_title: str
    podcast_artwork_url: Optional[str] = None
    enclosure_url: Optional[str] = None
    duration_secs: Optional[int] = None

class PlaylistEpisodeCreate(PlaylistEpisodeBase):
    position: Optional[int] = None

class PlaylistEpisodeResponse(PlaylistEpisodeBase):
    id: int
    playlist_id: int
    position: int
    is_completed: bool = False
    added_at: Optional[datetime] = None

    model_config = ConfigDict(from_attributes=True)

class PlaylistCreate(BaseModel):
    uuid: Optional[str] = None
    title: str
    description: Optional[str] = None
    is_smart: bool = False
    smart_rules: Optional[str] = None
    auto_remove_finished: bool = False

class PlaylistUpdate(BaseModel):
    title: Optional[str] = None
    description: Optional[str] = None
    is_smart: Optional[bool] = None
    smart_rules: Optional[str] = None
    auto_remove_finished: Optional[bool] = None

class PlaylistProgressUpdate(BaseModel):
    last_played_episode_guid: str
    last_played_position_secs: float

class PlaylistReorderRequest(BaseModel):
    episode_guids: List[str]

class PlaylistResponse(BaseModel):
    id: int
    uuid: str
    title: str
    description: Optional[str] = None
    is_smart: bool = False
    smart_rules: Optional[str] = None
    auto_remove_finished: bool = False
    last_played_episode_guid: Optional[str] = None
    last_played_position_secs: float = 0.0
    episode_count: int = 0
    created_at: Optional[datetime] = None
    updated_at: Optional[datetime] = None

    model_config = ConfigDict(from_attributes=True)

class PlaylistDetailResponse(PlaylistResponse):
    episodes: List[PlaylistEpisodeResponse] = []

