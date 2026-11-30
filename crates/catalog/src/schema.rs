//! Catalog database schema and migrations.
//!
//! Conventions (this project's own):
//! - Integer primary keys plus a UUID for anything that may be referenced from outside the database.
//! - Typed columns with CHECK constraints; foreign keys enforced.
//! - Event times are UTC milliseconds since the Unix epoch. Capture time is the camera's *local* wall-clock
//!   time as ISO-8601 text, with the UTC offset stored separately when known.
//! - Paths are stored as a root (absolute) plus a folder path relative to it, using '/' separators, so
//!   a whole tree can be relocated by updating one row.

use rusqlite::Connection;

pub const SCHEMA_VERSION: i64 = 8;

const V1: &str = r#"
CREATE TABLE meta (
    key   TEXT PRIMARY KEY,
    value TEXT NOT NULL
);

CREATE TABLE roots (
    id   INTEGER PRIMARY KEY,
    uuid TEXT NOT NULL UNIQUE,
    path TEXT NOT NULL UNIQUE
);

CREATE TABLE folders (
    id       INTEGER PRIMARY KEY,
    uuid     TEXT NOT NULL UNIQUE,
    root_id  INTEGER NOT NULL REFERENCES roots(id) ON DELETE CASCADE,
    rel_path TEXT NOT NULL,              -- '' for the root itself, else 'a/b'
    UNIQUE (root_id, rel_path)
);

CREATE TABLE files (
    id         INTEGER PRIMARY KEY,
    uuid       TEXT NOT NULL UNIQUE,
    folder_id  INTEGER NOT NULL REFERENCES folders(id) ON DELETE CASCADE,
    name       TEXT NOT NULL,
    size       INTEGER NOT NULL,
    mtime_ms   INTEGER NOT NULL,
    quick_hash TEXT NOT NULL,            -- lowercase name : size : mtime seconds (duplicate detection)
    UNIQUE (folder_id, name)
);
CREATE INDEX files_quick_hash ON files (quick_hash);

CREATE TABLE images (
    id             INTEGER PRIMARY KEY,
    uuid           TEXT NOT NULL UNIQUE,
    file_id        INTEGER NOT NULL REFERENCES files(id) ON DELETE CASCADE,
    imported_at    INTEGER NOT NULL,     -- UTC ms
    capture_time   TEXT,                 -- local 'YYYY-MM-DDTHH:MM:SS'
    capture_offset TEXT,                 -- e.g. '+01:00'
    rating         INTEGER NOT NULL DEFAULT 0 CHECK (rating BETWEEN 0 AND 5),
    flag           INTEGER NOT NULL DEFAULT 0 CHECK (flag IN (-1, 0, 1)),   -- -1 rejected, 1 picked
    label          TEXT CHECK (label IN ('red', 'yellow', 'green', 'blue', 'purple')),
    orientation    INTEGER NOT NULL DEFAULT 1 CHECK (orientation BETWEEN 1 AND 8),
    camera_make    TEXT,
    camera_model   TEXT,
    lens           TEXT,
    iso            INTEGER,
    exposure_time  REAL,
    f_number       REAL,
    focal_length   REAL
);
CREATE INDEX images_file ON images (file_id);
CREATE INDEX images_capture ON images (capture_time);

CREATE TABLE imports (
    id          INTEGER PRIMARY KEY,
    started_at  INTEGER NOT NULL,
    finished_at INTEGER,
    mode        TEXT NOT NULL
);

CREATE TABLE import_images (
    import_id INTEGER NOT NULL REFERENCES imports(id) ON DELETE CASCADE,
    image_id  INTEGER NOT NULL REFERENCES images(id) ON DELETE CASCADE,
    PRIMARY KEY (import_id, image_id)
);
"#;

/// v2: non-destructive editing. Settings are canonical JSON (see `pe_develop::canonical_json`).
const V2: &str = r#"
CREATE TABLE develop (
    image_id     INTEGER PRIMARY KEY REFERENCES images(id) ON DELETE CASCADE,
    settings     TEXT NOT NULL,
    digest       TEXT NOT NULL,
    current_step INTEGER,                -- history.id the current settings came from (NULL = none)
    updated_at   INTEGER NOT NULL
);

CREATE TABLE history (
    id         INTEGER PRIMARY KEY,
    image_id   INTEGER NOT NULL REFERENCES images(id) ON DELETE CASCADE,
    created_at INTEGER NOT NULL,
    label      TEXT NOT NULL,
    settings   TEXT NOT NULL,
    digest     TEXT NOT NULL
);
CREATE INDEX history_image ON history (image_id, id);

CREATE TABLE snapshots (
    id         INTEGER PRIMARY KEY,
    uuid       TEXT NOT NULL UNIQUE,
    image_id   INTEGER NOT NULL REFERENCES images(id) ON DELETE CASCADE,
    name       TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    settings   TEXT NOT NULL,
    digest     TEXT NOT NULL
);
CREATE INDEX snapshots_image ON snapshots (image_id);

CREATE TABLE presets (
    id         INTEGER PRIMARY KEY,
    uuid       TEXT NOT NULL UNIQUE,
    name       TEXT NOT NULL UNIQUE,
    groups     TEXT NOT NULL,            -- JSON array of group names
    settings   TEXT NOT NULL,
    created_at INTEGER NOT NULL
);
"#;

/// v3: export presets (settings are `pe_export::ExportSettings` JSON).
const V3: &str = r#"
CREATE TABLE export_presets (
    id         INTEGER PRIMARY KEY,
    uuid       TEXT NOT NULL UNIQUE,
    name       TEXT NOT NULL UNIQUE,
    settings   TEXT NOT NULL,
    created_at INTEGER NOT NULL
);
"#;

/// v4: library organisation. Collections (static, smart, and sets that contain them), hierarchical
/// keywords, virtual copies (extra image rows sharing a file, each with its own develop settings) and
/// stacks.
const V4: &str = r#"
CREATE TABLE stacks (
    id        INTEGER PRIMARY KEY,
    collapsed INTEGER NOT NULL DEFAULT 1 CHECK (collapsed IN (0, 1))
);

ALTER TABLE images ADD COLUMN master_id INTEGER REFERENCES images(id) ON DELETE CASCADE;
ALTER TABLE images ADD COLUMN copy_name TEXT;
ALTER TABLE images ADD COLUMN stack_id INTEGER REFERENCES stacks(id) ON DELETE SET NULL;
ALTER TABLE images ADD COLUMN stack_position INTEGER;
CREATE INDEX images_master ON images (master_id);
CREATE INDEX images_stack ON images (stack_id, stack_position);

CREATE TABLE collections (
    id         INTEGER PRIMARY KEY,
    uuid       TEXT NOT NULL UNIQUE,
    parent_id  INTEGER REFERENCES collections(id) ON DELETE CASCADE,
    kind       TEXT NOT NULL CHECK (kind IN ('set', 'collection', 'smart')),
    name       TEXT NOT NULL,
    rules      TEXT,                     -- smart collections: JSON rule set (see rules.rs)
    created_at INTEGER NOT NULL
);
CREATE INDEX collections_parent ON collections (parent_id);

CREATE TABLE collection_images (
    collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
    image_id      INTEGER NOT NULL REFERENCES images(id) ON DELETE CASCADE,
    added_at      INTEGER NOT NULL,
    PRIMARY KEY (collection_id, image_id)
);
CREATE INDEX collection_images_image ON collection_images (image_id);

CREATE TABLE keywords (
    id        INTEGER PRIMARY KEY,
    uuid      TEXT NOT NULL UNIQUE,
    parent_id INTEGER REFERENCES keywords(id) ON DELETE CASCADE,
    name      TEXT NOT NULL
);
CREATE INDEX keywords_parent ON keywords (parent_id, name);

CREATE TABLE image_keywords (
    image_id   INTEGER NOT NULL REFERENCES images(id) ON DELETE CASCADE,
    keyword_id INTEGER NOT NULL REFERENCES keywords(id) ON DELETE CASCADE,
    PRIMARY KEY (image_id, keyword_id)
);
CREATE INDEX image_keywords_keyword ON image_keywords (keyword_id);
"#;

/// v5: mask rasters (subject / sky selections) referenced by masks in develop settings.
/// v6: preset folders ('' = not in a folder).
const V6: &str = r#"
ALTER TABLE presets ADD COLUMN folder TEXT NOT NULL DEFAULT '';
"#;

const V5: &str = r#"
CREATE TABLE mask_rasters (
    id         TEXT PRIMARY KEY,         -- UUID, referenced from settings JSON
    image_id   INTEGER NOT NULL REFERENCES images(id) ON DELETE CASCADE,
    width      INTEGER NOT NULL,
    height     INTEGER NOT NULL,
    data       BLOB NOT NULL,            -- 8-bit grey, row-major, fractions of the oriented frame
    created_at INTEGER NOT NULL
);
CREATE INDEX mask_rasters_image ON mask_rasters (image_id);
"#;

/// v7: photo analysis (faces, focus, aesthetics, labels, text, feature print) for culling and search.
const V7: &str = r#"
CREATE TABLE analysis (
    image_id     INTEGER PRIMARY KEY REFERENCES images(id) ON DELETE CASCADE,
    version      INTEGER NOT NULL,          -- analyser version; a newer analyser redoes older rows
    analysed_at  INTEGER NOT NULL,          -- UTC ms
    faces        INTEGER NOT NULL DEFAULT 0,
    eyes_closed  INTEGER NOT NULL DEFAULT 0 CHECK (eyes_closed IN (0, 1)),
    focus        REAL,                      -- 0-1, sharpest face or salient region
    aesthetics   REAL,                      -- -1-1
    utility      INTEGER NOT NULL DEFAULT 0 CHECK (utility IN (0, 1)),
    horizon      REAL,                      -- degrees
    labels       TEXT NOT NULL DEFAULT '',  -- space-separated scene labels, for search
    text         TEXT,                      -- text recognised in the photo
    detail       TEXT NOT NULL DEFAULT '{}',-- the full analysis as JSON (faces, saliency, label confidences)
    featureprint BLOB,                      -- f32 little-endian image embedding
    best         INTEGER NOT NULL DEFAULT 0 CHECK (best IN (0, 1))  -- best pick of its similar group
);
"#;

/// v8: features for learning the photographer's style (cached per photo).
const V8: &str = r#"
CREATE TABLE style_features (
    image_id     INTEGER PRIMARY KEY REFERENCES images(id) ON DELETE CASCADE,
    version      INTEGER NOT NULL,
    features     BLOB NOT NULL,            -- f32 little-endian
    as_shot_t    REAL,                     -- camera white balance, when the edit uses a custom one
    as_shot_tint REAL
);
"#;

/// Connection-level settings applied on every open.
pub fn configure(conn: &Connection) -> rusqlite::Result<()> {
    conn.execute_batch(
        "PRAGMA journal_mode = WAL;
         PRAGMA synchronous = NORMAL;
         PRAGMA foreign_keys = ON;
         PRAGMA busy_timeout = 5000;",
    )
}

/// Create or upgrade the schema to [`SCHEMA_VERSION`].
pub fn migrate(conn: &mut Connection) -> rusqlite::Result<()> {
    let version: i64 = conn.query_row("PRAGMA user_version", [], |r| r.get(0))?;
    if version < 1 {
        let tx = conn.transaction()?;
        tx.execute_batch(V1)?;
        tx.execute(
            "INSERT INTO meta (key, value) VALUES ('created_by', ?1)",
            [concat!("photo-editor ", env!("CARGO_PKG_VERSION"))],
        )?;
        tx.pragma_update(None, "user_version", 1)?;
        tx.commit()?;
    }
    if version < 2 {
        let tx = conn.transaction()?;
        tx.execute_batch(V2)?;
        tx.pragma_update(None, "user_version", 2)?;
        tx.commit()?;
    }
    if version < 3 {
        let tx = conn.transaction()?;
        tx.execute_batch(V3)?;
        tx.pragma_update(None, "user_version", 3)?;
        tx.commit()?;
    }
    if version < 4 {
        let tx = conn.transaction()?;
        tx.execute_batch(V4)?;
        tx.pragma_update(None, "user_version", 4)?;
        tx.commit()?;
    }
    if version < 5 {
        let tx = conn.transaction()?;
        tx.execute_batch(V5)?;
        tx.pragma_update(None, "user_version", 5)?;
        tx.commit()?;
    }
    if version < 6 {
        let tx = conn.transaction()?;
        tx.execute_batch(V6)?;
        tx.pragma_update(None, "user_version", 6)?;
        tx.commit()?;
    }
    if version < 7 {
        let tx = conn.transaction()?;
        tx.execute_batch(V7)?;
        tx.pragma_update(None, "user_version", 7)?;
        tx.commit()?;
    }
    if version < 8 {
        let tx = conn.transaction()?;
        tx.execute_batch(V8)?;
        tx.pragma_update(None, "user_version", 8)?;
        tx.commit()?;
    }
    Ok(())
}
