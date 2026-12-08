//! `pe`: command-line front end to the photo-editor core, used for development and testing.

use std::fs::File;
use std::io::BufWriter;
use std::path::{Path, PathBuf};
use std::time::Instant;

use anyhow::{bail, Context, Result};
use clap::{Args, Parser, Subcommand};
use pe_pipeline::{Demosaic, Settings, WhiteBalance};

#[derive(Parser)]
#[command(name = "pe", version, about = "photo-editor development CLI")]
struct Cli {
    #[command(subcommand)]
    cmd: Cmd,
}

#[derive(Subcommand)]
enum Cmd {
    /// Print what the decoder sees in a raw file.
    Info { input: PathBuf },
    /// Render a raw file to a 16-bit sRGB TIFF.
    Render {
        input: PathBuf,
        output: PathBuf,
        #[command(flatten)]
        opts: RenderOpts,
    },
    /// Print the default settings as JSON (a starting point for --settings files).
    Settings,
    /// Create a new, empty catalog (a folder, conventionally named *.pecat).
    New { catalog: PathBuf },
    /// Import files or folders into a catalog.
    Import {
        catalog: PathBuf,
        sources: Vec<PathBuf>,
        /// Copy into this folder (organised by --template) instead of cataloguing in place.
        #[arg(long)]
        copy_to: Option<PathBuf>,
        /// Folder template for --copy-to, from capture date: %Y %m %d %H %M %S.
        #[arg(long, default_value = "%Y/%Y-%m-%d")]
        template: String,
        /// Import files even if they look like duplicates of catalogued files.
        #[arg(long)]
        allow_duplicates: bool,
        /// Only the given folders, not their subfolders.
        #[arg(long)]
        no_recurse: bool,
    },
    /// List images in a catalog.
    Ls {
        catalog: PathBuf,
        #[arg(long, default_value_t = 0)]
        min_rating: u8,
        /// Full query as JSON, e.g. '{"collectionId": 3}' or '{"text": "owl", "collapseStacks": true}'.
        #[arg(long)]
        query: Option<String>,
        /// Print JSON instead of a table.
        #[arg(long)]
        json: bool,
    },
    /// Run a library command (JSON): collections, keywords, versions, stacks, e.g.
    /// `pe library Lib.pecat --command '{"command":"addKeywords","imageIds":[1],"paths":["Birds"]}'`.
    Library {
        catalog: PathBuf,
        #[arg(long)]
        command: String,
    },
    /// Run a photo-analysis command (JSON) on a catalog, e.g.
    /// `pe analysis Lib.pecat --command '{"command":"similarGroups"}'`.
    Analysis {
        catalog: PathBuf,
        #[arg(long)]
        command: String,
    },
    /// Ask Claude to describe an edit as slider changes (needs ANTHROPIC_API_KEY), e.g.
    /// `pe assist Lib.pecat 7 --prompt "warmer, lift the shadows"`. Prints the proposal; --apply commits it.
    Assist {
        catalog: PathBuf,
        id: i64,
        /// What to change; leave out with --coach.
        #[arg(long, default_value = "")]
        prompt: String,
        /// Ask the edit coach what would improve the photo instead.
        #[arg(long)]
        coach: bool,
        #[arg(long, default_value = pe_assist::DEFAULT_MODEL)]
        model: String,
        #[arg(long)]
        apply: bool,
        /// Ask as a follow-up to a saved answer (its JSON, as printed here); --after-prompt is what was asked.
        #[arg(long)]
        after: Option<PathBuf>,
        #[arg(long, default_value = "")]
        after_prompt: String,
    },
    /// Turn a description into auto-collection rules with Claude (needs ANTHROPIC_API_KEY), e.g.
    /// `pe describe-collection Lib.pecat "beach photos with closed eyes from last summer"`.
    DescribeCollection {
        catalog: PathBuf,
        text: String,
        #[arg(long, default_value = pe_assist::DEFAULT_MODEL)]
        model: String,
    },
    /// Evals for Assist (evals/README.md): run the cases, summarise your Assist log, score my style.
    #[command(subcommand)]
    Eval(EvalCmd),
    /// List folders in a catalog with image counts.
    Folders { catalog: PathBuf },
    /// List develop presets; import preset files (.pepreset or XMP develop presets) or export one.
    Presets {
        catalog: PathBuf,
        /// Preset files to import.
        #[arg(long)]
        import: Vec<PathBuf>,
        /// Id of a preset to export (with --to).
        #[arg(long)]
        export: Option<i64>,
        #[arg(long)]
        to: Option<PathBuf>,
    },
    /// Run a develop command (JSON) on images and print their new state, e.g.
    /// `pe develop Lib.pecat 7 '{"command":"set","settings":{"exposure":0.5}}'`.
    Develop {
        catalog: PathBuf,
        ids: Vec<i64>,
        #[arg(long)]
        command: String,
    },
    /// Export images from a catalog (all images if no ids are given).
    Export {
        catalog: PathBuf,
        ids: Vec<i64>,
        /// Destination folder.
        #[arg(long)]
        to: PathBuf,
        /// JSON export settings file (see `pe export-settings`); flags below override it.
        #[arg(long)]
        settings: Option<PathBuf>,
        /// jpeg | png | tiff | original
        #[arg(long)]
        format: Option<String>,
        /// JPEG quality 1-100.
        #[arg(long)]
        quality: Option<u8>,
        /// 16-bit PNG/TIFF.
        #[arg(long)]
        sixteen_bit: bool,
        /// srgb | p3 | adobe | prophoto
        #[arg(long)]
        space: Option<String>,
        /// Resize so the long edge is this many pixels.
        #[arg(long)]
        long_edge: Option<u32>,
        /// File name template, e.g. "{date}_{seq:3}".
        #[arg(long)]
        name: Option<String>,
        /// Disable output sharpening.
        #[arg(long)]
        no_sharpen: bool,
    },
    /// Print the default export settings as JSON.
    ExportSettings,
    /// Write an image's grid thumbnail (JPEG).
    Thumb {
        catalog: PathBuf,
        id: i64,
        output: PathBuf,
    },
}

#[derive(Args)]
struct RenderOpts {
    /// JSON settings file; individual flags below override it.
    #[arg(long)]
    settings: Option<PathBuf>,
    /// Exposure in stops.
    #[arg(long, allow_hyphen_values = true)]
    exposure: Option<f32>,
    /// -100..100
    #[arg(long, allow_hyphen_values = true)]
    contrast: Option<f32>,
    /// -100..100
    #[arg(long, allow_hyphen_values = true)]
    highlights: Option<f32>,
    /// -100..100
    #[arg(long, allow_hyphen_values = true)]
    shadows: Option<f32>,
    /// -100..100
    #[arg(long, allow_hyphen_values = true)]
    whites: Option<f32>,
    /// -100..100
    #[arg(long, allow_hyphen_values = true)]
    blacks: Option<f32>,
    /// White balance: "as-shot", "auto", or "<kelvin>[,<tint>]" e.g. "5500,10".
    #[arg(long)]
    wb: Option<String>,
    /// Point curve "x,y;x,y;..." on 0..255 display values.
    #[arg(long)]
    curve: Option<String>,
    /// Use the fast (soft) demosaic.
    #[arg(long)]
    fast: bool,
    /// Do not rotate/flip according to the camera orientation.
    #[arg(long)]
    no_orient: bool,
}

#[derive(Subcommand)]
enum EvalCmd {
    /// Run eval cases: replays cached answers (free); --live asks Claude for missing or stale ones.
    Run {
        /// describe, selection, coach, collections or all.
        #[arg(long, default_value = "all")]
        suite: String,
        /// Call Claude for cases without a current cached answer (needs ANTHROPIC_API_KEY).
        #[arg(long)]
        live: bool,
        #[arg(long, default_value = "claude-sonnet-5-5")]
        model: String,
        /// Stop before spending more than this, in US dollars.
        #[arg(long, default_value_t = 1.0)]
        max_spend: f64,
        #[arg(long, default_value = "evals")]
        dir: PathBuf,
        #[arg(long, default_value = "fixtures/raw")]
        raw: PathBuf,
        /// Also run the LLM judges that met the bar on test (pins, coach): raw and corrected pass
        /// rates. Off by default; cached, so a replay costs nothing.
        #[arg(long)]
        judges: bool,
    },
    /// Summarise the app's Assist log (default: ~/Library/Application Support/Fixtone/assist-traces.jsonl).
    Traces { file: Option<PathBuf> },
    /// Score Auto (my style) by leave-one-out on a copy of a catalog (the catalog is not changed).
    Style { catalog: PathBuf },
    /// LLM judges validated against your labels (evals/judges/README.md).
    #[command(subcommand)]
    Judge(JudgeCmd),
    /// Render before/after previews for the latest run (or --run) and start the review app.
    Review {
        #[arg(long)]
        run: Option<PathBuf>,
        #[arg(long, default_value = "evals")]
        dir: PathBuf,
        #[arg(long, default_value = "fixtures/raw")]
        raw: PathBuf,
        #[arg(long, default_value = "claude-sonnet-5-5")]
        model: String,
    },
}

#[derive(Subcommand)]
enum JudgeCmd {
    /// Build the items to label (all three judges) from the saved answers in evals/runs.
    Items {
        #[arg(long, default_value = "evals")]
        dir: PathBuf,
        #[arg(long, default_value = "fixtures/raw")]
        raw: PathBuf,
        #[arg(long, default_value_t = 7)]
        seed: u64,
    },
    /// Add a fresh batch of unseen items for one judge, for a new test set or a spot-check (--run).
    Batch {
        #[arg(long)]
        judge: String,
        #[arg(long, default_value_t = 18)]
        real: usize,
        #[arg(long, default_value_t = 7)]
        deliberate: usize,
        #[arg(long, default_value = "evals")]
        dir: PathBuf,
        #[arg(long, default_value = "fixtures/raw")]
        raw: PathBuf,
        #[arg(long, default_value_t = 11)]
        seed: u64,
        /// Only answers from this run folder (evals/runs/<run>): a spot-check on new answers.
        #[arg(long)]
        run: Option<String>,
    },
    /// Split a judge's labelled items into train / dev / test (stratified; written once).
    Split {
        #[arg(long)]
        judge: String,
        #[arg(long, default_value = "evals")]
        dir: PathBuf,
        #[arg(long, default_value_t = 7)]
        seed: u64,
        /// Re-split even though splits.json exists (only before any judge run).
        #[arg(long)]
        force: bool,
    },
    /// Run a judge on a split and report its agreement with your labels.
    Run {
        #[arg(long)]
        judge: String,
        /// dev (iterate), test (measure once, at the end) or spot (a check on new answers after a prompt change).
        #[arg(long, default_value = "dev")]
        split: String,
        #[arg(long)]
        live: bool,
        #[arg(long, default_value = "claude-sonnet-5-5")]
        model: String,
        #[arg(long, default_value_t = 1.0)]
        max_spend: f64,
        #[arg(long, default_value = "evals")]
        dir: PathBuf,
    },
}

fn judge(cmd: JudgeCmd) -> Result<()> {
    use pe_evals::judges;
    match cmd {
        JudgeCmd::Items { dir, raw, seed } => {
            let out = dir.join("judges");
            let counts = judges::build_items(
                &dir.join("cases"),
                &raw,
                &dir.join("runs"),
                &out,
                "claude-sonnet-5-5",
                seed,
            )?;
            for (j, real, fake) in counts {
                println!(
                    "{j:>6}: {real} real, {fake} deliberate fails  ({})",
                    out.join(&j).join("items.jsonl").display()
                );
            }
            println!("label them: python3 evals/review/label.py");
            Ok(())
        }
        JudgeCmd::Batch {
            judge,
            real,
            deliberate,
            dir,
            raw,
            seed,
            run,
        } => {
            let out = dir.join("judges");
            let (r, f) = judges::build_batch(
                &dir.join("cases"),
                &raw,
                &dir.join("runs"),
                &out,
                "claude-sonnet-5-5",
                seed,
                &judge,
                real,
                deliberate,
                run.as_deref(),
            )?;
            println!("{judge}: added {r} real, {f} deliberate fails; label them: python3 evals/review/label.py");
            Ok(())
        }
        JudgeCmd::Split {
            judge,
            dir,
            seed,
            force,
        } => {
            let jd = dir.join("judges");
            let path = jd.join(&judge).join("splits.json");
            anyhow::ensure!(
                !path.exists() || force,
                "{} exists; splits are fixed once made (--force before any run)",
                path.display()
            );
            let items = judges::load_items(&jd, &judge)?;
            let labels = judges::load_labels(&jd, &judge)?;
            let s = judges::split(&items, &labels, seed);
            std::fs::write(&path, serde_json::to_vec_pretty(&s)?)?;
            for name in ["train", "dev", "test"] {
                let ids: Vec<&String> = s
                    .iter()
                    .filter(|(_, v)| *v == name)
                    .map(|(k, _)| k)
                    .collect();
                let pass = ids
                    .iter()
                    .filter(|id| labels[id.as_str()].label == "pass")
                    .count();
                println!(
                    "{name:>5}: {} items ({pass} pass, {} fail)",
                    ids.len(),
                    ids.len() - pass
                );
            }
            Ok(())
        }
        JudgeCmd::Run {
            judge,
            split,
            live,
            model,
            max_spend,
            dir,
        } => {
            anyhow::ensure!(
                ["dev", "test", "spot"].contains(&split.as_str()),
                "split: dev, test or spot"
            );
            let jd = dir.join("judges");
            let key = std::env::var("ANTHROPIC_API_KEY").unwrap_or_default();
            anyhow::ensure!(
                !live || !key.trim().is_empty(),
                "--live needs ANTHROPIC_API_KEY"
            );
            let cfg = judges::RunCfg {
                dir: &jd,
                judge: &judge,
                split: &split,
                model: &model,
                key: &key,
                live,
                max_spend,
            };
            let (verdicts, spent) = judges::run(&cfg)?;
            let items = judges::load_items(&jd, &judge)?;
            let labels = judges::load_labels(&jd, &judge)?;
            let md = judges::report(&judge, &split, &model, &verdicts, &items, &labels);
            let out = jd.join(&judge).join(format!("{split}-report.md"));
            std::fs::write(&out, &md)?;
            std::fs::write(
                jd.join(&judge).join(format!("{split}-verdicts.json")),
                serde_json::to_vec_pretty(&verdicts)?,
            )?;
            print!("{}", md.split("## Disagreements").next().unwrap_or(""));
            println!("spent ${spent:.3}; full report: {}", out.display());
            Ok(())
        }
    }
}

fn eval(cmd: EvalCmd) -> Result<()> {
    match cmd {
        EvalCmd::Judge(j) => judge(j),
        EvalCmd::Run {
            suite,
            live,
            model,
            max_spend,
            dir,
            raw,
            judges,
        } => {
            let suites = pe_evals::cases::Suite::parse(&suite)
                .context("suite: describe, selection, coach, collections or all")?;
            let key = std::env::var("ANTHROPIC_API_KEY").unwrap_or_default();
            anyhow::ensure!(
                !live || !key.trim().is_empty(),
                "--live needs ANTHROPIC_API_KEY"
            );
            let cfg = pe_evals::Config {
                cases_dir: dir.join("cases"),
                cache_dir: dir.join("cache"),
                raw_dir: raw,
                model: model.clone(),
                live,
                key,
                max_spend,
            };
            let (calls, est) = pe_evals::plan(&cfg, &suites)?;
            if live {
                eprintln!("{calls} uncached request(s), about ${est:.2} with {model} (limit ${max_spend:.2})");
                anyhow::ensure!(est <= max_spend, "estimated ${est:.2} is over --max-spend ${max_spend:.2}: raise it or run one --suite at a time");
            }
            let (results, spent) = pe_evals::run(&cfg, &suites)?;
            let mut report = pe_evals::report(&results, spent, &model);
            if judges {
                let (md, judged) = pe_evals::judges::judge_results(
                    &dir.join("judges"),
                    &cfg.cases_dir,
                    &cfg.raw_dir,
                    &results,
                    &model,
                    "claude-sonnet-5-5",
                    &cfg.key,
                    live,
                    max_spend,
                )?;
                report = format!("{report}\n{md}\nJudges spent ${judged:.3}.\n");
            }
            let stamp = std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)?
                .as_secs();
            let out = dir.join("runs").join(stamp.to_string());
            std::fs::create_dir_all(&out)?;
            std::fs::write(out.join("summary.md"), &report)?;
            let mut traces = String::new();
            for r in &results {
                traces += &serde_json::to_string(&serde_json::json!({
                    "suite": r.suite.name(), "id": r.id, "tuple": r.tuple, "passed": r.passed(),
                    "status": format!("{:?}", r.status),
                    "checks": r.outcomes.iter().map(|o| serde_json::json!({"check": o.check, "pass": o.pass, "detail": o.detail})).collect::<Vec<_>>(),
                    "answer": r.trace, "spent": r.spent,
                }))?;
                traces.push('\n');
            }
            std::fs::write(out.join("traces.jsonl"), traces)?;
            println!("{report}");
            eprintln!("wrote {}", out.display());
            Ok(())
        }
        EvalCmd::Traces { file } => {
            let path = file.unwrap_or_else(|| {
                PathBuf::from(std::env::var("HOME").unwrap_or_default())
                    .join("Library/Application Support/Fixtone/assist-traces.jsonl")
            });
            let text = std::fs::read_to_string(&path)
                .with_context(|| format!("no log at {}", path.display()))?;
            let mut kinds: std::collections::BTreeMap<String, (usize, f64)> = Default::default();
            let mut outcomes: std::collections::BTreeMap<String, usize> = Default::default();
            let (mut amount_sum, mut amount_n, mut offs) = (0.0, 0usize, 0usize);
            for line in text.lines() {
                let Ok(v) = serde_json::from_str::<serde_json::Value>(line) else {
                    continue;
                };
                match v["type"].as_str() {
                    Some("request") => {
                        let k = kinds
                            .entry(v["kind"].as_str().unwrap_or("?").to_string())
                            .or_default();
                        k.0 += 1;
                        k.1 += v["costUsd"].as_f64().unwrap_or(0.0);
                    }
                    Some("outcome") => {
                        *outcomes
                            .entry(v["outcome"].as_str().unwrap_or("?").to_string())
                            .or_default() += 1;
                        if v["outcome"] == "applied" {
                            amount_sum += v["amount"].as_f64().unwrap_or(1.0);
                            amount_n += 1;
                            offs += v["off"].as_array().map_or(0, |a| a.len());
                        }
                    }
                    _ => {}
                }
            }
            println!("Assist log: {}", path.display());
            for (k, (n, c)) in &kinds {
                println!("  {k:<10} {n:>4} request(s)  ${c:.3}");
            }
            for (o, n) in &outcomes {
                println!("  {o:<10} {n:>4}");
            }
            if amount_n > 0 {
                println!(
                    "  applied with an average Amount of {:.0}%, {offs} suggestion(s) turned off",
                    amount_sum / amount_n as f64 * 100.0
                );
            }
            Ok(())
        }
        EvalCmd::Review {
            run,
            dir,
            raw,
            model,
        } => {
            let run = match run {
                Some(r) => r,
                None => {
                    let mut runs: Vec<PathBuf> = std::fs::read_dir(dir.join("runs"))?
                        .filter_map(|e| e.ok().map(|e| e.path()))
                        .filter(|p| p.join("traces.jsonl").exists())
                        .collect();
                    runs.sort();
                    runs.pop().context("no runs yet: pe eval run first")?
                }
            };
            let cfg = pe_evals::Config {
                cases_dir: dir.join("cases"),
                cache_dir: dir.join("cache"),
                raw_dir: raw,
                model,
                live: false,
                key: String::new(),
                max_spend: 0.0,
            };
            let n = pe_evals::previews(&cfg, &run.join("img"))?;
            eprintln!(
                "rendered {n} before/after pair(s) into {}",
                run.join("img").display()
            );
            // The visibility check (provisional thresholds, evals/FAILURES.md F9).
            let vis: Vec<serde_json::Value> =
                serde_json::from_slice(&std::fs::read(run.join("img/visible.json"))?)?;
            let subtle: Vec<String> = vis
                .iter()
                .filter(|v| v["tooSubtle"] == true)
                .map(|v| {
                    format!(
                        "{} ({:.1} < {:.1})",
                        v["id"].as_str().unwrap_or("?"),
                        v["selection"]
                            .as_f64()
                            .unwrap_or(v["whole"].as_f64().unwrap_or(0.0)),
                        v["needs"].as_f64().unwrap_or(0.0)
                    )
                })
                .collect();
            let scored = vis.iter().filter(|v| !v["needs"].is_null()).count();
            eprintln!(
                "visible enough: {}/{scored}{}",
                scored - subtle.len(),
                if subtle.is_empty() {
                    String::new()
                } else {
                    format!("; too subtle: {}", subtle.join(", "))
                }
            );
            println!(
                "python3 {} {}",
                dir.join("review/server.py").display(),
                run.display()
            );
            Ok(())
        }
        EvalCmd::Style { catalog } => {
            // predict_style caches features in the catalog, so score a throwaway copy.
            let copy = std::env::temp_dir().join(format!("pe-style-eval-{}", std::process::id()));
            copy_dir(&catalog, &copy)?;
            let result = (|| -> Result<pe_catalog::style::StyleEval> {
                let mut cat = pe_catalog::Catalog::open(&copy)?;
                Ok(cat.style_eval()?)
            })();
            let _ = std::fs::remove_dir_all(&copy);
            let e = result?;
            if e.photos == 0 {
                println!(
                    "Nothing to score: Auto (my style) learns from at least {} edited photos, and each one is predicted from the others.",
                    pe_catalog::style::MIN_EXAMPLES
                );
                return Ok(());
            }
            println!(
                "Auto (my style), leave-one-out over {} edited photo(s). Mean absolute error:",
                e.photos
            );
            println!(
                "  {:<12} {:>8} {:>10} {:>14}",
                "slider", "model", "defaults", "mean of edits"
            );
            for k in &e.keys {
                let better = if k.model <= k.mean_of_others.min(k.defaults) {
                    "✓"
                } else {
                    " "
                };
                println!(
                    "  {:<12} {:>8.2} {:>10.2} {:>14.2} {better}",
                    k.key, k.model, k.defaults, k.mean_of_others
                );
            }
            for (c, n, err) in &e.by_confidence {
                println!(
                    "  {c:<7} confidence: {n} photo(s), mean error {:.1}% of range",
                    err * 100.0
                );
            }
            Ok(())
        }
    }
}

fn copy_dir(from: &std::path::Path, to: &std::path::Path) -> Result<()> {
    std::fs::create_dir_all(to)?;
    for e in std::fs::read_dir(from)? {
        let e = e?;
        let dest = to.join(e.file_name());
        if e.file_type()?.is_dir() {
            copy_dir(&e.path(), &dest)?;
        } else {
            std::fs::copy(e.path(), dest)?;
        }
    }
    Ok(())
}

fn main() -> Result<()> {
    match Cli::parse().cmd {
        Cmd::Info { input } => info(&input),
        Cmd::Render {
            input,
            output,
            opts,
        } => render(&input, &output, &settings_from(&opts)?),
        Cmd::Settings => {
            println!("{}", serde_json::to_string_pretty(&Settings::default())?);
            Ok(())
        }
        Cmd::New { catalog } => {
            pe_catalog::Catalog::create(&catalog)?;
            println!("created {}", catalog.display());
            Ok(())
        }
        Cmd::Import {
            catalog,
            sources,
            copy_to,
            template,
            allow_duplicates,
            no_recurse,
        } => {
            let mut cat = pe_catalog::Catalog::open(&catalog)?;
            let opts = pe_catalog::ImportOptions {
                mode: match copy_to {
                    Some(dest) => pe_catalog::ImportMode::Copy { dest, template },
                    None => pe_catalog::ImportMode::Add,
                },
                recursive: !no_recurse,
                skip_duplicates: !allow_duplicates,
                ..Default::default()
            };
            let t0 = Instant::now();
            let report = cat.import(&sources, &opts, &mut |p| {
                eprint!("\r{}/{}", p.done, p.total)
            })?;
            eprintln!();
            println!(
                "found {}, imported {}, duplicates {}, already in catalog {}, failed {}, missing thumbnails {} ({:.1?})",
                report.found,
                report.imported,
                report.duplicates,
                report.already_in_catalog,
                report.failed.len(),
                report.thumbnails_failed,
                t0.elapsed()
            );
            for (p, e) in &report.failed {
                println!("  failed: {p}: {e}");
            }
            Ok(())
        }
        Cmd::Ls {
            catalog,
            min_rating,
            query,
            json,
        } => {
            let cat = pe_catalog::Catalog::open(&catalog)?;
            let mut q: pe_catalog::Query = match query {
                Some(s) => serde_json::from_str(&s)?,
                None => Default::default(),
            };
            q.min_rating = q.min_rating.max(min_rating);
            let rows = cat.images(&q)?;
            if json {
                println!("{}", serde_json::to_string_pretty(&rows)?);
            } else {
                for r in rows {
                    println!(
                        "{:>6}  {:<19}  {}{:<5}  {:<28}  {}",
                        r.id,
                        r.capture_time.as_deref().unwrap_or("-"),
                        "*".repeat(r.rating as usize),
                        "",
                        r.camera.as_deref().unwrap_or("-"),
                        r.path
                    );
                }
            }
            Ok(())
        }
        Cmd::Folders { catalog } => {
            for f in pe_catalog::Catalog::open(&catalog)?.folders()? {
                println!("{:>6}  {:>6}  {}", f.id, f.image_count, f.path);
            }
            Ok(())
        }
        Cmd::Presets {
            catalog,
            import,
            export,
            to,
        } => {
            let mut cat = pe_catalog::Catalog::open(&catalog)?;
            for f in &import {
                let text = std::fs::read_to_string(f)?;
                let name = f
                    .file_name()
                    .map(|n| n.to_string_lossy().into_owned())
                    .unwrap_or_default();
                let r = cat.import_preset(&text, &name)?;
                println!(
                    "imported \"{}\" ({} groups)",
                    r.preset.name,
                    r.preset.groups.len()
                );
                if !r.approximated.is_empty() {
                    println!("  approximated: {}", r.approximated.join(", "));
                }
                if !r.left_out.is_empty() {
                    println!(
                        "  left out: {} [{}]",
                        r.left_out.join(", "),
                        r.unmapped.join(", ")
                    );
                }
            }
            if let Some(id) = export {
                let text = cat.export_preset(id)?;
                match &to {
                    Some(p) => std::fs::write(p, text)?,
                    None => print!("{text}"),
                }
            }
            if import.is_empty() && export.is_none() {
                for p in cat.presets()? {
                    let groups: Vec<&str> = p.groups.iter().map(|g| g.label()).collect();
                    let folder = if p.folder.is_empty() {
                        String::new()
                    } else {
                        format!("{} / ", p.folder)
                    };
                    println!("{:>4}  {folder}{}  [{}]", p.id, p.name, groups.join(", "));
                }
            }
            Ok(())
        }
        Cmd::Library { catalog, command } => {
            let mut cat = pe_catalog::Catalog::open(&catalog)?;
            let cmd: pe_catalog::LibraryCommand = serde_json::from_str(&command)?;
            println!(
                "{}",
                serde_json::to_string_pretty(&cat.library_execute(&cmd)?)?
            );
            Ok(())
        }
        Cmd::Assist {
            catalog,
            id,
            prompt,
            coach,
            model,
            apply,
            after,
            after_prompt,
        } => {
            let mut cat = pe_catalog::Catalog::open(&catalog)?;
            let img = cat.image(id)?.context("no such photo")?;
            let frame = pe_raw::decode_file(std::path::Path::new(&img.path))?;
            let settings = cat.render_settings(id)?;
            let as_shot = pe_pipeline::wb::temperature_of(&frame.xyz_to_cam, frame.wb);
            let req = pe_assist::Request {
                prompt: prompt.clone(),
                settings,
                as_shot_temperature: as_shot.map(|t| t.0),
                as_shot_tint: as_shot.map(|t| t.1),
                model,
                history: match &after {
                    Some(path) => {
                        let prev: serde_json::Value =
                            serde_json::from_str(&std::fs::read_to_string(path)?)?;
                        vec![serde_json::from_value(serde_json::json!({
                            "prompt": after_prompt,
                            "explanation": prev["explanation"],
                            "changes": prev["changes"].as_array().map(|cs| cs.iter()
                                .map(|c| serde_json::json!({"key": c["key"], "to": c["to"]})).collect::<Vec<_>>()),
                        }))?]
                    }
                    None => vec![],
                },
                selection: None,
                preview_aspect: None,
            };
            let jpeg = pe_assist::preview_jpeg(&frame, &req.settings);
            let key = std::env::var("ANTHROPIC_API_KEY").unwrap_or_default();
            let p = if coach {
                let c = pe_assist::coach(&key, &req, jpeg.as_deref())
                    .map_err(|e| anyhow::anyhow!("{} ({})", e, e.kind()))?;
                println!("{}", serde_json::to_string_pretty(&c.observations)?);
                c.proposal
            } else {
                if prompt.trim().is_empty() {
                    bail!("give --prompt, or --coach");
                }
                pe_assist::describe_edit(&key, &req, jpeg.as_deref())
                    .map_err(|e| anyhow::anyhow!("{} ({})", e, e.kind()))?
            };
            println!("{}", serde_json::to_string_pretty(&p)?);
            if apply && !p.changes.is_empty() {
                let new = pe_assist::apply(&req, &p.changes);
                cat.develop_execute(
                    &[id],
                    &pe_catalog::DevelopCommand::Set {
                        settings: new,
                        label: Some(if coach {
                            "Edit coach".to_string()
                        } else {
                            format!("Assist: {}", prompt.trim())
                        }),
                    },
                )?;
            }
            Ok(())
        }
        Cmd::Eval(e) => eval(e),
        Cmd::DescribeCollection {
            catalog,
            text,
            model,
        } => {
            let cat = pe_catalog::Catalog::open(&catalog)?;
            let vocab: pe_assist::Vocabulary =
                serde_json::from_value(serde_json::to_value(cat.rule_vocabulary()?)?)?;
            let key = std::env::var("ANTHROPIC_API_KEY").unwrap_or_default();
            let a =
                pe_assist::describe_collection(&key, &text, &vocab, &pe_assist::today(), &model)
                    .map_err(|e| anyhow::anyhow!("{} ({})", e, e.kind()))?;
            let (rules, count) = cat.check_rules(&a.rules)?;
            println!(
                "{}",
                serde_json::to_string_pretty(&serde_json::json!({
                    "name": a.name, "rules": rules, "count": count, "costUsd": a.cost_usd
                }))?
            );
            Ok(())
        }
        Cmd::Analysis { catalog, command } => {
            let mut cat = pe_catalog::Catalog::open(&catalog)?;
            let cmd: pe_catalog::AnalysisCommand = serde_json::from_str(&command)?;
            println!(
                "{}",
                serde_json::to_string_pretty(&cat.analysis_execute(&cmd)?)?
            );
            Ok(())
        }
        Cmd::Develop {
            catalog,
            ids,
            command,
        } => {
            let mut cat = pe_catalog::Catalog::open(&catalog)?;
            let cmd: pe_catalog::DevelopCommand = serde_json::from_str(&command)?;
            println!(
                "{}",
                serde_json::to_string_pretty(&cat.develop_execute(&ids, &cmd)?)?
            );
            Ok(())
        }
        Cmd::Export {
            catalog,
            ids,
            to,
            settings,
            format,
            quality,
            sixteen_bit,
            space,
            long_edge,
            name,
            no_sharpen,
        } => {
            use pe_export::{Format, Resize, TiffCompression};
            let cat = pe_catalog::Catalog::open(&catalog)?;
            let mut s: pe_export::ExportSettings = match settings {
                Some(p) => serde_json::from_str(&std::fs::read_to_string(&p)?)?,
                None => Default::default(),
            };
            s.destination = to;
            if let Some(f) = format {
                s.format = match f.as_str() {
                    "jpeg" | "jpg" => Format::Jpeg {
                        quality: quality.unwrap_or(90),
                    },
                    "png" => Format::Png { sixteen_bit },
                    "tiff" | "tif" => Format::Tiff {
                        sixteen_bit,
                        compression: TiffCompression::Lzw,
                    },
                    "original" => Format::Original,
                    other => bail!("unknown format {other}"),
                };
            } else if let (Some(q), Format::Jpeg { .. }) = (quality, s.format) {
                s.format = Format::Jpeg { quality: q };
            }
            if let Some(sp) = space {
                s.color_space = match sp.as_str() {
                    "srgb" => pe_colour::ColorSpace::Srgb,
                    "p3" => pe_colour::ColorSpace::DisplayP3,
                    "adobe" => pe_colour::ColorSpace::AdobeRgb,
                    "prophoto" => pe_colour::ColorSpace::ProPhoto,
                    other => bail!("unknown colour space {other}"),
                };
            }
            if let Some(px) = long_edge {
                s.resize = Resize::LongEdge { pixels: px };
            }
            if let Some(n) = name {
                s.file_naming = n;
            }
            if no_sharpen {
                s.sharpen = None;
            }
            let ids = if ids.is_empty() {
                cat.images(&Default::default())?
                    .iter()
                    .map(|i| i.id)
                    .collect()
            } else {
                ids
            };
            let t0 = Instant::now();
            let r = cat.export(&ids, &s, &mut |p| eprint!("\r{}/{}", p.done, p.total))?;
            eprintln!();
            println!(
                "written {}, skipped {}, failed {} ({:.1?}) — {}",
                r.written.len(),
                r.skipped.len(),
                r.failed.len(),
                t0.elapsed(),
                pe_export::describe(&s)
            );
            for (p, e) in &r.failed {
                println!("  failed: {p}: {e}");
            }
            Ok(())
        }
        Cmd::ExportSettings => {
            println!(
                "{}",
                serde_json::to_string_pretty(&pe_export::ExportSettings::default())?
            );
            Ok(())
        }
        Cmd::Thumb {
            catalog,
            id,
            output,
        } => {
            let cat = pe_catalog::Catalog::open(&catalog)?;
            let jpeg = cat.thumbnail(id)?.context("no thumbnail available")?;
            std::fs::write(&output, jpeg)?;
            Ok(())
        }
    }
}

fn settings_from(o: &RenderOpts) -> Result<Settings> {
    let mut s: Settings = match &o.settings {
        Some(p) => serde_json::from_str(
            &std::fs::read_to_string(p).with_context(|| format!("reading {}", p.display()))?,
        )
        .with_context(|| format!("parsing {}", p.display()))?,
        None => Settings::default(),
    };
    let set = |dst: &mut f32, v: Option<f32>| {
        if let Some(v) = v {
            *dst = v
        }
    };
    set(&mut s.exposure, o.exposure);
    set(&mut s.contrast, o.contrast);
    set(&mut s.highlights, o.highlights);
    set(&mut s.shadows, o.shadows);
    set(&mut s.whites, o.whites);
    set(&mut s.blacks, o.blacks);
    if let Some(wb) = &o.wb {
        s.white_balance = parse_wb(wb)?;
    }
    if let Some(c) = &o.curve {
        s.tone_curve = parse_curve(c)?;
    }
    if o.fast {
        s.demosaic = Demosaic::Fast;
    }
    if o.no_orient {
        s.apply_orientation = false;
    }
    Ok(s)
}

fn parse_wb(s: &str) -> Result<WhiteBalance> {
    Ok(match s {
        "as-shot" | "asshot" => WhiteBalance::AsShot,
        "auto" => WhiteBalance::Auto,
        _ => {
            let mut it = s.split(',');
            let temperature: f32 = it
                .next()
                .unwrap_or("")
                .trim()
                .parse()
                .context("--wb kelvin")?;
            let tint: f32 = it
                .next()
                .map(|t| t.trim().parse())
                .transpose()
                .context("--wb tint")?
                .unwrap_or(0.0);
            WhiteBalance::Custom { temperature, tint }
        }
    })
}

fn parse_curve(s: &str) -> Result<Vec<[f32; 2]>> {
    s.split(';')
        .filter(|p| !p.trim().is_empty())
        .map(|p| {
            let v: Vec<f32> = p
                .split(',')
                .map(|n| n.trim().parse())
                .collect::<Result<_, _>>()?;
            if v.len() != 2 {
                bail!("curve point must be x,y: {p:?}");
            }
            Ok([v[0], v[1]])
        })
        .collect()
}

fn info(input: &Path) -> Result<()> {
    let f = pe_raw::decode_file(input).with_context(|| format!("decoding {}", input.display()))?;
    println!("camera       {} {}", f.make, f.model);
    println!("size         {} x {}", f.width, f.height);
    match &f.layout {
        pe_raw::Layout::Mosaic(cfa) => {
            println!("layout       mosaic {}x{} CFA", cfa.width, cfa.height)
        }
        pe_raw::Layout::LinearRgb => println!("layout       linear RGB"),
    }
    println!("as-shot wb   {:.4} {:.4} {:.4}", f.wb[0], f.wb[1], f.wb[2]);
    if let Some((t, tint)) = pe_pipeline::wb::temperature_of(&f.xyz_to_cam, f.wb) {
        println!("as-shot      {t:.0} K, tint {tint:+.0}");
    }
    println!("orientation  {}", f.orientation);
    if let Some(l) = &f.lens {
        println!(
            "lens         {} ({} mm, f/{})",
            l.name, l.focal_length, l.aperture
        );
    }
    if f.rendered {
        println!("rendered     yes (JPEG: display-referred)");
    }
    if let Some(x) = pe_raw::dng::read_extras_file(input).filter(|_| {
        input
            .extension()
            .is_some_and(|e| e.eq_ignore_ascii_case("dng"))
    }) {
        println!(
            "dng baseline {:+.2} EV (not applied: renders match native raws)",
            x.baseline_exposure
        );
        for (i, l) in x.opcodes.iter().enumerate() {
            for op in l {
                let name = match op {
                    pe_raw::dng::Opcode::WarpRectilinear(_) => "WarpRectilinear",
                    pe_raw::dng::Opcode::FixVignetteRadial { .. } => "FixVignetteRadial",
                    pe_raw::dng::Opcode::GainMap(_) => "GainMap",
                };
                println!("dng opcode   list {}: {name} (applied)", i + 1);
            }
        }
        for id in &x.skipped {
            println!("dng opcode   id {id}: not supported, skipped");
        }
    }
    Ok(())
}

fn render(input: &Path, output: &Path, settings: &Settings) -> Result<()> {
    let t0 = Instant::now();
    let frame =
        pe_raw::decode_file(input).with_context(|| format!("decoding {}", input.display()))?;
    let t1 = Instant::now();
    let img = pe_pipeline::render(&frame, settings)?;
    let pixels = pe_pipeline::to_u16(&img);
    let t2 = Instant::now();
    write_tiff16(output, img.width, img.height, &pixels)?;
    eprintln!(
        "{} {} {}x{}: decode {:?}, render {:?}, write {:?}",
        frame.make,
        frame.model,
        img.width,
        img.height,
        t1 - t0,
        t2 - t1,
        t2.elapsed()
    );
    Ok(())
}

pub fn write_tiff16(path: &Path, width: usize, height: usize, rgb: &[u16]) -> Result<()> {
    use tiff::encoder::{colortype::RGB16, TiffEncoder};
    let file = File::create(path).with_context(|| format!("creating {}", path.display()))?;
    let mut enc = TiffEncoder::new(BufWriter::new(file))?;
    enc.write_image::<RGB16>(width as u32, height as u32, rgb)?;
    Ok(())
}
