from sqlalchemy import create_engine, event, text
from sqlalchemy.engine import Engine
from sqlalchemy.orm import declarative_base, sessionmaker
import os

DATABASE_URL = os.getenv("DATABASE_URL", "sqlite:///data/polar.db")
engine = create_engine(DATABASE_URL, connect_args={"check_same_thread": False, "timeout": 15})

@event.listens_for(Engine, "connect")
def set_sqlite_pragma(dbapi_connection, connection_record):
    if DATABASE_URL.startswith("sqlite"):
        cursor = dbapi_connection.cursor()
        cursor.execute("PRAGMA journal_mode=WAL")
        cursor.execute("PRAGMA synchronous=NORMAL")
        cursor.close()

SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)
Base = declarative_base()

def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()

def init_db():
    from . import models  # Ensure all models are registered
    Base.metadata.create_all(bind=engine)
    
    # Run lightweight schema migrations for existing SQLite databases
    try:
        with engine.connect() as conn:
            if engine.dialect.name == "sqlite":
                # Check podcasts columns
                pod_cols = [row[1] for row in conn.execute(text("PRAGMA table_info(podcasts)")).fetchall()]
                if pod_cols:
                    for col_name, col_type in [
                        ("artwork_url", "VARCHAR"),
                        ("itunes_id", "VARCHAR"),
                        ("website_url", "VARCHAR"),
                    ]:
                        if col_name not in pod_cols:
                            conn.execute(text(f"ALTER TABLE podcasts ADD COLUMN {col_name} {col_type}"))
                            conn.commit()

                # Ensure unique index on episode_progress(podcast_id, episode_guid)
                conn.execute(text(
                    "CREATE UNIQUE INDEX IF NOT EXISTS ix_episode_progress_pod_guid "
                    "ON episode_progress (podcast_id, episode_guid)"
                ))
                conn.commit()

                # Check play_history columns
                hist_cols = [row[1] for row in conn.execute(text("PRAGMA table_info(play_history)")).fetchall()]
                if hist_cols:
                    columns_to_add = [
                        ("completion_type", "VARCHAR DEFAULT 'finished'"),
                        ("episode_duration_secs", "INTEGER"),
                        ("time_listened_secs", "INTEGER"),
                        ("rating", "INTEGER"),
                        ("personal_note", "TEXT"),
                        ("created_at", "DATETIME"),
                        ("updated_at", "DATETIME"),
                    ]
                    for col_name, col_type in columns_to_add:
                        if col_name not in hist_cols:
                            conn.execute(text(f"ALTER TABLE play_history ADD COLUMN {col_name} {col_type}"))
                            conn.commit()

                    # Normalize any records where is_skipped = 1 but completion_type != 'skipped'
                    conn.execute(text("UPDATE play_history SET completion_type = 'skipped' WHERE is_skipped = 1 AND completion_type != 'skipped'"))
                    conn.commit()

                # Check device_syncs columns
                dev_cols = [row[1] for row in conn.execute(text("PRAGMA table_info(device_syncs)")).fetchall()]
                if dev_cols:
                    if "device_name" not in dev_cols:
                        conn.execute(text("ALTER TABLE device_syncs ADD COLUMN device_name VARCHAR"))
                    if "last_sync_at" not in dev_cols:
                        conn.execute(text("ALTER TABLE device_syncs ADD COLUMN last_sync_at DATETIME"))
                    if "sync_token" not in dev_cols:
                        conn.execute(text("ALTER TABLE device_syncs ADD COLUMN sync_token VARCHAR"))
                    conn.commit()

                # One-time migration: backfill legacy podcasts.subscribed=1 into subscriptions table
                migrated = conn.execute(
                    text("SELECT value FROM app_settings WHERE key = 'migration_subscriptions_v1'")
                ).fetchone()
                if not migrated:
                    if pod_cols and "subscribed" in pod_cols:
                        conn.execute(text("""
                            INSERT OR IGNORE INTO subscriptions (
                                podcast_id,
                                sync_order,
                                sync_limit,
                                sync_start_after_guid,
                                subscribed_at,
                                updated_at
                            )
                            SELECT
                                id,
                                COALESCE(NULLIF(sync_order, ''), 'oldest_first'),
                                COALESCE(sync_limit, 5),
                                sync_start_after_guid,
                                COALESCE(created_at, CURRENT_TIMESTAMP),
                                COALESCE(created_at, CURRENT_TIMESTAMP)
                            FROM podcasts
                            WHERE subscribed = 1
                        """))
                    conn.execute(text(
                        "INSERT OR REPLACE INTO app_settings (key, value) VALUES ('migration_subscriptions_v1', 'done')"
                    ))
                    conn.commit()
    except Exception as e:
        print(f"DB migration notice: {e}")
