CREATE TABLE pulse_artwork_backfill (
 track_id TEXT PRIMARY KEY,
 owner_id TEXT NOT NULL,
 status TEXT NOT NULL DEFAULT 'queued',
 attempts INTEGER NOT NULL DEFAULT 0,
 lease TEXT,
 lease_until INTEGER NOT NULL DEFAULT 0,
 next_at INTEGER NOT NULL DEFAULT 0,
 note TEXT NOT NULL DEFAULT '',
 created_at INTEGER NOT NULL,
 updated_at INTEGER NOT NULL
);
--> statement-breakpoint
CREATE INDEX pulse_artwork_backfill_queue ON pulse_artwork_backfill(owner_id,status,next_at,created_at);
