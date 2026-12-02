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
    /// Run a library command (JSON): collections, keywords, virtual copies, stacks, e.g.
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
    },
    /// Turn a description into smart-collection rules with Claude (needs ANTHROPIC_API_KEY), e.g.
    /// `pe describe-collection Lib.pecat "beach photos with closed eyes from last summer"`.
    DescribeCollection {
        catalog: PathBuf,
        text: String,
        #[arg(long, default_value = pe_assist::DEFAULT_MODEL)]
        model: String,
    },
    /// List folders in a catalog with image counts.
    Folders { catalog: PathBuf },
    /// List develop presets; import preset files (.pepreset or Adobe-style .xmp) or export one.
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
                history: vec![],
                selection: None,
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
