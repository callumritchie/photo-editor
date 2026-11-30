//! Photo catalog: a folder `Name.pecat/` holding `catalog.sqlite` (records), `thumbs.sqlite` (grid
//! thumbnails) and `previews.sqlite` (cached loupe previews; safe to delete).

pub mod analysis;
pub mod develop;
pub mod export;
pub mod import;
pub mod library;
pub mod presets;
pub mod render;
pub mod rules;
pub mod schema;
pub mod style;
mod time;

use std::path::{Path, PathBuf};

use pe_preview::{PreviewStore, ThumbStore};
use rusqlite::{params, Connection, OptionalExtension};
use serde::Serialize;

pub use analysis::{Analysis, AnalysisBadges, AnalysisCommand, Face, GroupOptions, SimilarGroup};
pub use develop::{DevelopCommand, DevelopState, HistoryStep, Preset, Snapshot};
pub use export::ExportPreset;
pub use import::{ImportMode, ImportOptions, ImportProgress, ImportReport};
pub use library::{CollectionKind, CollectionRow, KeywordRow, LibraryCommand};
pub use pe_develop::Group;
pub use pe_export::{ExportReport, ExportSettings};
pub use pe_pipeline::Settings;
pub use render::{RenderJob, RenderStores};
pub use rules::{Condition, Field, Match, Op, Rule, RuleSet};

#[derive(Debug, thiserror::Error)]
pub enum CatalogError {
    #[error("database: {0}")]
    Db(#[from] rusqlite::Error),
    #[error("io: {0}")]
    Io(#[from] std::io::Error),
    #[error("preview: {0}")]
    Preview(#[from] pe_preview::PreviewError),
    #[error("{0}")]
    Invalid(String),
}

pub type Result<T> = std::result::Result<T, CatalogError>;

/// Flag state of an image.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Flag {
    Rejected = -1,
    None = 0,
    Picked = 1,
}

impl Flag {
    fn from_i64(v: i64) -> Self {
        match v {
            -1 => Flag::Rejected,
            1 => Flag::Picked,
            _ => Flag::None,
        }
    }
}

pub const LABELS: [&str; 5] = ["red", "yellow", "green", "blue", "purple"];

/// One image as listed in the grid.
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ImageRow {
    pub id: i64,
    pub uuid: String,
    pub folder_id: i64,
    pub path: String,
    pub name: String,
    pub capture_time: Option<String>,
    pub rating: u8,
    pub flag: Flag,
    pub label: Option<String>,
    pub orientation: u8,
    pub camera: Option<String>,
    pub lens: Option<String>,
    pub iso: Option<u32>,
    pub exposure_time: Option<f64>,
    pub f_number: Option<f64>,
    pub focal_length: Option<f64>,
    /// Virtual copy: its name ("Copy 1"); `None` for an original.
    pub copy_name: Option<String>,
    pub master_id: Option<i64>,
    pub stack_id: Option<i64>,
    /// 0 = top of the stack.
    pub stack_position: Option<i64>,
    pub stack_size: i64,
    pub stack_collapsed: bool,
    /// Culling badges from photo analysis; `None` until the photo has been analysed.
    pub analysis: Option<AnalysisBadges>,
}

/// A folder with its image count (direct children only).
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FolderRow {
    pub id: i64,
    pub root_path: String,
    pub rel_path: String,
    pub path: String,
    pub image_count: i64,
}

/// Sort order of a grid query.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, serde::Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum Sort {
    #[default]
    CaptureTime,
    FileName,
    Rating,
    Imported,
}

/// Grid query.
#[derive(Debug, Clone, Default, serde::Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Query {
    /// Photos in this collection (smart collections are evaluated).
    pub collection_id: Option<i64>,
    /// Photos with this keyword or one below it.
    pub keyword_id: Option<i64>,
    /// Free text: file name, camera, lens, keywords.
    pub text: Option<String>,
    /// Further conditions (the library filter bar).
    pub rules: Option<RuleSet>,
    /// Show only the top photo of collapsed stacks.
    pub collapse_stacks: bool,
    pub sort: Sort,
    pub descending: bool,
    /// Restrict to one folder (and, if `recursive`, its subfolders).
    pub folder_id: Option<i64>,
    pub recursive: bool,
    pub min_rating: u8,
    /// Only images with this flag (-1, 0, 1).
    pub flag: Option<i8>,
    pub label: Option<String>,
}

pub struct Catalog {
    dir: PathBuf,
    pub(crate) conn: Connection,
    thumbs: ThumbStore,
    pub(crate) previews: PreviewStore,
}

const IMAGE_SELECT: &str = "SELECT i.id, i.uuid, f.folder_id, r.path, fo.rel_path, f.name, i.capture_time, i.rating, i.flag,
       i.label, i.orientation, i.camera_make, i.camera_model, i.lens, i.iso, i.exposure_time, i.f_number, i.focal_length,
       i.copy_name, i.master_id, i.stack_id, i.stack_position,
       CASE WHEN i.stack_id IS NULL THEN 0 ELSE (SELECT COUNT(*) FROM images s WHERE s.stack_id = i.stack_id) END,
       COALESCE(st.collapsed, 0),
       a.image_id IS NOT NULL, a.faces, a.eyes_closed, a.focus, a.aesthetics, a.utility, a.best
FROM images i JOIN files f ON f.id = i.file_id JOIN folders fo ON fo.id = f.folder_id JOIN roots r ON r.id = fo.root_id
LEFT JOIN stacks st ON st.id = i.stack_id
LEFT JOIN analysis a ON a.image_id = i.id";

fn join_path(root: &str, rel: &str, name: &str) -> String {
    let mut p = PathBuf::from(root);
    if !rel.is_empty() {
        p.push(rel);
    }
    p.push(name);
    p.to_string_lossy().into_owned()
}

fn image_from_row(r: &rusqlite::Row) -> rusqlite::Result<ImageRow> {
    let root: String = r.get(3)?;
    let rel: String = r.get(4)?;
    let name: String = r.get(5)?;
    let make: Option<String> = r.get(11)?;
    let model: Option<String> = r.get(12)?;
    let camera = match (make, model) {
        (Some(a), Some(b)) if b.starts_with(&a) => Some(b),
        (Some(a), Some(b)) => Some(format!("{a} {b}")),
        (a, b) => a.or(b),
    };
    Ok(ImageRow {
        id: r.get(0)?,
        uuid: r.get(1)?,
        folder_id: r.get(2)?,
        path: join_path(&root, &rel, &name),
        name,
        capture_time: r.get(6)?,
        rating: r.get::<_, i64>(7)? as u8,
        flag: Flag::from_i64(r.get(8)?),
        label: r.get(9)?,
        orientation: r.get::<_, i64>(10)? as u8,
        camera,
        lens: r.get(13)?,
        iso: r.get::<_, Option<i64>>(14)?.map(|v| v as u32),
        exposure_time: r.get(15)?,
        f_number: r.get(16)?,
        focal_length: r.get(17)?,
        copy_name: r.get(18)?,
        master_id: r.get(19)?,
        stack_id: r.get(20)?,
        stack_position: r.get(21)?,
        stack_size: r.get(22)?,
        stack_collapsed: r.get::<_, i64>(23)? != 0,
        analysis: if r.get::<_, bool>(24)? {
            let focus: Option<f64> = r.get(27)?;
            Some(AnalysisBadges {
                faces: r.get(25)?,
                eyes_closed: r.get(26)?,
                soft_focus: focus.is_some_and(|f| f < analysis::SOFT_FOCUS),
                aesthetics: r.get(28)?,
                utility: r.get(29)?,
                best: r.get(30)?,
            })
        } else {
            None
        },
    })
}

impl Catalog {
    /// Create a new catalog directory. Fails if it already exists.
    pub fn create(dir: &Path) -> Result<Self> {
        if dir.exists() {
            return Err(CatalogError::Invalid(format!(
                "{} already exists",
                dir.display()
            )));
        }
        std::fs::create_dir_all(dir)?;
        Self::open(dir)
    }

    /// Open (and migrate if needed) an existing catalog directory.
    pub fn open(dir: &Path) -> Result<Self> {
        if !dir.is_dir() {
            return Err(CatalogError::Invalid(format!(
                "{} is not a catalog",
                dir.display()
            )));
        }
        let mut conn = Connection::open(dir.join("catalog.sqlite"))?;
        schema::configure(&conn)?;
        schema::migrate(&mut conn)?;
        let thumbs = ThumbStore::open(&dir.join("thumbs.sqlite"))?;
        let previews = PreviewStore::open(&dir.join("previews.sqlite"))?;
        let cat = Self {
            dir: dir.to_path_buf(),
            conn,
            thumbs,
            previews,
        };
        cat.read_missing_image_metadata()?;
        Ok(cat)
    }

    /// Once per catalog: read EXIF for JPEGs imported before import read it (no camera and no
    /// capture time), and drop their thumbnails and previews so rotation takes effect.
    fn read_missing_image_metadata(&self) -> Result<()> {
        const KEY: &str = "image_exif_read";
        let done: Option<String> = self
            .conn
            .query_row("SELECT value FROM meta WHERE key = ?1", [KEY], |r| r.get(0))
            .optional()?;
        if done.is_some() {
            return Ok(());
        }
        let rows: Vec<(i64, String)> = {
            let mut st = self.conn.prepare(
                "SELECT i.id, r.path, fo.rel_path, f.name
                 FROM images i JOIN files f ON f.id = i.file_id JOIN folders fo ON fo.id = f.folder_id
                      JOIN roots r ON r.id = fo.root_id
                 WHERE i.camera_make IS NULL AND i.capture_time IS NULL
                   AND (LOWER(f.name) LIKE '%.jpg' OR LOWER(f.name) LIKE '%.jpeg')",
            )?;
            let it = st.query_map([], |r| {
                Ok((
                    r.get::<_, i64>(0)?,
                    join_path(
                        &r.get::<_, String>(1)?,
                        &r.get::<_, String>(2)?,
                        &r.get::<_, String>(3)?,
                    ),
                ))
            })?;
            it.collect::<rusqlite::Result<_>>()?
        };
        for (id, path) in rows {
            let m = pe_raw::meta::image_metadata(Path::new(&path));
            self.conn.execute(
                "UPDATE images SET capture_time = ?2, capture_offset = ?3, orientation = ?4,
                     camera_make = ?5, camera_model = ?6, lens = ?7, iso = ?8, exposure_time = ?9,
                     f_number = ?10, focal_length = ?11
                 WHERE id = ?1",
                rusqlite::params![
                    id,
                    m.capture_time,
                    m.capture_offset,
                    m.orientation.clamp(1, 8),
                    m.make,
                    m.model,
                    m.lens,
                    m.iso,
                    m.exposure_time,
                    m.f_number,
                    m.focal_length
                ],
            )?;
            if m.orientation != 1 {
                self.thumbs.remove(id)?;
                self.previews.remove(id)?;
            }
        }
        self.conn.execute(
            "INSERT OR REPLACE INTO meta (key, value) VALUES (?1, '1')",
            [KEY],
        )?;
        Ok(())
    }

    pub fn dir(&self) -> &Path {
        &self.dir
    }

    /// Images matching `q`, ordered by capture time then file name.
    pub fn images(&self, q: &Query) -> Result<Vec<ImageRow>> {
        let mut sql = format!("{IMAGE_SELECT} WHERE i.rating >= ?1");
        let mut args: Vec<rusqlite::types::Value> = vec![(q.min_rating as i64).into()];
        if let Some(fid) = q.folder_id {
            if q.recursive {
                sql += " AND f.folder_id IN (SELECT c.id FROM folders c, folders p WHERE p.id = ?2 AND c.root_id = p.root_id
                          AND (p.rel_path = '' OR c.rel_path = p.rel_path OR c.rel_path LIKE p.rel_path || '/%'))";
            } else {
                sql += " AND f.folder_id = ?2";
            }
            args.push(fid.into());
        }
        if let Some(flag) = q.flag {
            sql += &format!(" AND i.flag = ?{}", args.len() + 1);
            args.push((flag as i64).into());
        }
        if let Some(label) = &q.label {
            sql += &format!(" AND i.label = ?{}", args.len() + 1);
            args.push(label.clone().into());
        }
        // Collection, keyword and text filters are expressed as rules too.
        let mut rules: Vec<Rule> = Vec::new();
        if let Some(c) = q.collection_id {
            rules.push(Rule::Condition(Condition {
                field: Field::Collection,
                op: Op::Is,
                value: c.into(),
                value2: serde_json::Value::Null,
            }));
        }
        if let Some(t) = q.text.as_deref().map(str::trim).filter(|t| !t.is_empty()) {
            for word in t.split_whitespace() {
                rules.push(Rule::Condition(Condition {
                    field: Field::Text,
                    op: Op::Contains,
                    value: word.into(),
                    value2: serde_json::Value::Null,
                }));
            }
        }
        if let Some(r) = &q.rules {
            rules.push(Rule::Group(r.clone()));
        }
        if !rules.is_empty() {
            let cond = rules::compile(
                &RuleSet {
                    matching: Match::All,
                    rules,
                },
                &mut args,
                self,
            )
            .map_err(|e| CatalogError::Invalid(e.to_string()))?;
            sql += &format!(" AND {cond}");
        }
        if let Some(k) = q.keyword_id {
            sql += &format!(
                " AND EXISTS (SELECT 1 FROM image_keywords ik WHERE ik.image_id = i.id AND ik.keyword_id IN (
                    WITH RECURSIVE d(id) AS (SELECT ?{n} UNION SELECT k.id FROM keywords k JOIN d ON k.parent_id = d.id)
                    SELECT id FROM d))",
                n = args.len() + 1
            );
            args.push(k.into());
        }
        if q.collapse_stacks {
            sql += " AND (i.stack_id IS NULL OR st.collapsed = 0 OR i.stack_position = 0)";
        }
        let dir = if q.descending { "DESC" } else { "ASC" };
        // Stack members stay together, top first, after their top photo.
        let key = match q.sort {
            Sort::CaptureTime => {
                format!("i.capture_time IS NULL, i.capture_time {dir}, f.name {dir}")
            }
            Sort::FileName => format!("f.name {dir}, i.capture_time {dir}"),
            Sort::Rating => format!("i.rating {dir}, i.capture_time, f.name"),
            Sort::Imported => format!("i.imported_at {dir}, f.name"),
        };
        sql +=
            &format!(" ORDER BY {key}, COALESCE(i.master_id, i.id), i.master_id IS NOT NULL, i.id");
        let mut stmt = self.conn.prepare(&sql)?;
        let rows = stmt.query_map(rusqlite::params_from_iter(args), image_from_row)?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    pub fn image(&self, id: i64) -> Result<Option<ImageRow>> {
        Ok(self
            .conn
            .query_row(
                &format!("{IMAGE_SELECT} WHERE i.id = ?1"),
                [id],
                image_from_row,
            )
            .optional()?)
    }

    pub fn image_count(&self) -> Result<i64> {
        Ok(self
            .conn
            .query_row("SELECT COUNT(*) FROM images", [], |r| r.get(0))?)
    }

    pub fn folders(&self) -> Result<Vec<FolderRow>> {
        let mut stmt = self.conn.prepare(
            "SELECT fo.id, r.path, fo.rel_path,
                    (SELECT COUNT(*) FROM files f JOIN images i ON i.file_id = f.id WHERE f.folder_id = fo.id)
             FROM folders fo JOIN roots r ON r.id = fo.root_id ORDER BY r.path, fo.rel_path",
        )?;
        let rows = stmt.query_map([], |r| {
            let root: String = r.get(1)?;
            let rel: String = r.get(2)?;
            Ok(FolderRow {
                id: r.get(0)?,
                path: join_path(&root, &rel, ""),
                root_path: root,
                rel_path: rel,
                image_count: r.get(3)?,
            })
        })?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    pub fn set_rating(&mut self, ids: &[i64], rating: u8) -> Result<()> {
        if rating > 5 {
            return Err(CatalogError::Invalid(format!(
                "rating {rating} out of range"
            )));
        }
        self.update_each(
            ids,
            "UPDATE images SET rating = ?2 WHERE id = ?1",
            rating as i64,
        )
    }

    pub fn set_flag(&mut self, ids: &[i64], flag: Flag) -> Result<()> {
        self.update_each(
            ids,
            "UPDATE images SET flag = ?2 WHERE id = ?1",
            flag as i64,
        )
    }

    pub fn set_label(&mut self, ids: &[i64], label: Option<&str>) -> Result<()> {
        if let Some(l) = label {
            if !LABELS.contains(&l) {
                return Err(CatalogError::Invalid(format!("unknown label {l}")));
            }
        }
        let tx = self.conn.transaction()?;
        for id in ids {
            tx.execute(
                "UPDATE images SET label = ?2 WHERE id = ?1",
                params![id, label],
            )?;
        }
        tx.commit()?;
        Ok(())
    }

    fn update_each(&mut self, ids: &[i64], sql: &str, value: i64) -> Result<()> {
        let tx = self.conn.transaction()?;
        {
            let mut stmt = tx.prepare(sql)?;
            for id in ids {
                stmt.execute(params![id, value])?;
            }
        }
        tx.commit()?;
        Ok(())
    }

    /// Grid thumbnail JPEG, generated and stored on first request if missing.
    pub fn thumbnail(&self, id: i64) -> Result<Option<Vec<u8>>> {
        // Unedited photos show the camera preview; edited ones a render with their settings.
        let settings = self.develop_settings(id)?;
        let d = pe_develop::digest(&settings);
        let wanted = if d == pe_develop::digest(&Settings::default()) {
            pe_preview::EMBEDDED.to_string()
        } else {
            d
        };
        if let Some((jpeg, have)) = self.thumbs.get_with_digest(id)? {
            if have == wanted {
                return Ok(Some(jpeg));
            }
        }
        let Some(img) = self.image(id)? else {
            return Ok(None);
        };
        let path = Path::new(&img.path);
        let made = if wanted == pe_preview::EMBEDDED {
            pe_preview::make_thumbnail(path, img.orientation)
        } else {
            // Rendered with the edits; formats the pipeline cannot render (e.g. JPEG, for now) fall back
            // to the plain image.
            pe_preview::make_rendered_thumbnail(path, &settings)
                .or_else(|_| pe_preview::make_thumbnail(path, img.orientation))
        };
        match made {
            Ok((w, h, jpeg)) => {
                self.thumbs.put(id, w, h, &jpeg, &wanted)?;
                Ok(Some(jpeg))
            }
            Err(_) => Ok(None),
        }
    }

    pub(crate) fn thumbs(&self) -> &ThumbStore {
        &self.thumbs
    }

    /// SQLite integrity check of the catalog database ("ok" when healthy).
    pub fn integrity_check(&self) -> Result<String> {
        Ok(self
            .conn
            .query_row("PRAGMA integrity_check", [], |r| r.get(0))?)
    }
}
