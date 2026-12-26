use crate::{
    photo::{CHILD, Photo, Visual, is_asset_id},
    profile::Profile,
    snapshot::FileStamp,
};
use anyhow::{Context, Result, ensure};
use base64::{Engine, engine::general_purpose::STANDARD};
use serde::Serialize;
use std::{
    collections::HashMap,
    fs::{self, Permissions},
    io::{BufWriter, Write},
    os::unix::fs::{DirBuilderExt, PermissionsExt},
    path::{Path, PathBuf},
    process::{Command, Stdio},
    time::UNIX_EPOCH,
};

const PREVIEW_SUFFIX: &str = "_4_5005_c.jpeg";
const MINIMUM_PREVIEW_PERCENT: usize = 95;

type PreviewIndex = HashMap<String, Option<PathBuf>>;

fn index_previews(dir: &Path, index: &mut PreviewIndex, depth: u8) -> Result<()> {
    for entry in fs::read_dir(dir)? {
        let entry = entry?;
        let kind = entry.file_type()?;
        if depth > 0 && kind.is_dir() {
            index_previews(&entry.path(), index, depth - 1)?;
        } else if kind.is_file()
            && let Some(id) = entry
                .file_name()
                .to_str()
                .and_then(|name| name.strip_suffix(PREVIEW_SUFFIX))
            && is_asset_id(id)
        {
            // Duplicate derivative names are ambiguous regardless of traversal order.
            index
                .entry(id.to_ascii_uppercase())
                .and_modify(|path| *path = None)
                .or_insert_with(|| Some(entry.path()));
        }
    }
    Ok(())
}

fn prepare_cache(cache: &Path) -> Result<()> {
    fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(cache)?;
    let metadata = fs::symlink_metadata(cache)?;
    ensure!(
        metadata.is_dir(),
        "The preview cache must be a local directory"
    );
    if metadata.permissions().mode() & 0o077 != 0 {
        fs::set_permissions(cache, Permissions::from_mode(0o700))?;
    }
    Ok(())
}

#[derive(Serialize)]
struct Sample<'a> {
    id: &'a str,
    version: &'a str,
    path: &'a Path,
}

fn refresh(cache: &Path, work: &[Sample<'_>]) -> Result<()> {
    let helper = std::env::current_exe()?.with_file_name("Analyze");
    let mut child = Command::new(helper)
        .arg(cache)
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .context("Cannot start the local Vision analyzer")?;
    let mut write = || -> Result<()> {
        let mut pipe = BufWriter::new(child.stdin.take().context("No analyzer input stream")?);
        for row in work {
            serde_json::to_writer(&mut pipe, row)?;
            pipe.write_all(b"\n")?;
        }
        pipe.flush()?;
        Ok(())
    };
    if let Err(error) = write() {
        let _ = child.kill();
        let _ = child.wait();
        return Err(error).context("Cannot send previews to the local Vision analyzer");
    }
    ensure!(child.wait()?.success(), "Vision analysis failed");
    Ok(())
}

fn version_for(stamp: &FileStamp) -> Result<String> {
    // Native consumes this version and it participates in published edition keys.
    let seconds = stamp.modified.duration_since(UNIX_EPOCH)?.as_secs();
    Ok(format!("1-{}-{seconds}", stamp.size))
}

fn read_analysis(cache: &Path, id: &str, version: &str) -> Option<(Visual, Vec<f32>)> {
    let path = cache.join(format!("{id}.json"));
    if !fs::symlink_metadata(&path).ok()?.is_file() {
        return None;
    }
    let mut visual: Visual = serde_json::from_slice(&fs::read(path).ok()?).ok()?;
    if visual.version != version
        || visual.aspect <= 0.0
        || visual
            .boxes
            .iter()
            .any(|rect| rect[2] <= 0.0 || rect[3] <= 0.0)
    {
        return None;
    }
    let data = STANDARD.decode(std::mem::take(&mut visual.vector)).ok()?;
    let norm = data
        .iter()
        .map(|&x| (f32::from(x) - 128.).powi(2))
        .sum::<f32>()
        .sqrt();
    if norm == 0.0 {
        return None;
    }
    let feature = data
        .into_iter()
        .map(|x| (f32::from(x) - 128.) / norm)
        .collect();
    Some((visual, feature))
}

struct Preview<'a> {
    path: &'a Path,
    stamp: FileStamp,
    version: String,
    analysis: Option<(Visual, Vec<f32>)>,
}

pub fn analyze(
    library: &Path,
    state: &Path,
    photos: Vec<Photo>,
    profile: &Profile,
) -> Result<Vec<Photo>> {
    let cache = state.join("cache");
    prepare_cache(&cache).context("Cannot open the local preview cache")?;
    let mut index = PreviewIndex::new();
    index_previews(&library.join("resources/derivatives"), &mut index, 3)
        .context("Cannot read local Photos previews")?;
    let mut previews = Vec::with_capacity(photos.len());
    for photo in &photos {
        let Some(path) = index.get(&photo.id.to_ascii_uppercase()) else {
            previews.push(None);
            continue;
        };
        let path = path.as_deref().context("Ambiguous Photos preview")?;
        let preview = FileStamp::read(path)?
            .map(|stamp| -> Result<_> {
                let version = version_for(&stamp)?;
                let analysis = read_analysis(&cache, &photo.id, &version);
                Ok(Preview {
                    path,
                    stamp,
                    version,
                    analysis,
                })
            })
            .transpose()?;
        previews.push(preview);
    }

    let work: Vec<_> = photos
        .iter()
        .zip(&previews)
        .filter_map(|(photo, preview)| {
            let preview = preview.as_ref()?;
            preview.analysis.is_none().then_some(Sample {
                id: &photo.id,
                version: &preview.version,
                path: preview.path,
            })
        })
        .collect();
    if !work.is_empty() {
        refresh(&cache, &work)?;
    }
    let refreshed = work.len();
    let total = photos.len();
    let mut analyzed = Vec::with_capacity(total);
    for (mut photo, preview) in photos.into_iter().zip(previews) {
        let Some(preview) = preview else { continue };
        if FileStamp::read(preview.path)? != Some(preview.stamp) {
            // A helper result written while Photos replaces a preview has unknown provenance.
            // Remove it even if the replacement has the same size and timestamp version.
            let file = cache.join(format!("{}.json", photo.id));
            match fs::remove_file(file) {
                Ok(()) => {}
                Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
                Err(error) => {
                    return Err(error).context("Cannot clear the stale preview cache entry");
                }
            }
            continue;
        }
        let Some((visual, feature)) = preview
            .analysis
            .or_else(|| read_analysis(&cache, &photo.id, &preview.version))
        else {
            continue;
        };
        photo.v = visual;
        photo.feature = feature;
        photo.conflict = photo.has(CHILD) && photo.day < profile.milestone;
        photo.milestone =
            (profile.milestone.as_str()..=profile.through.as_str()).contains(&photo.day.as_str());
        analyzed.push(photo);
    }
    ensure!(
        analyzed.len() * 100 >= total * MINIMUM_PREVIEW_PERCENT,
        "Too few cached previews. Waiting for Photos to finish syncing."
    );
    eprintln!(
        "{} analyzed, {} refreshed, {} deferred",
        analyzed.len(),
        refreshed,
        total - analyzed.len()
    );
    Ok(analyzed)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn invalid_cache_entries_need_refresh() -> Result<()> {
        let temp = tempfile::tempdir()?;
        let id = "550E8400-E29B-41D4-A716-446655440000";
        let version = "1-100-10";
        let mut record = serde_json::json!({"version":version,"aspect":1.0,"vector":"gIE=","beauty":0.0,"detail":0.0,"exposure":0.0,"quality":0.0,"boxes":[],"utility":false,"document":false,"festive":false});
        let path = temp.path().join(format!("{id}.json"));
        fs::write(&path, record.to_string())?;
        assert_eq!(
            read_analysis(temp.path(), id, version).unwrap().1,
            [0.0, 1.0]
        );
        assert!(read_analysis(temp.path(), id, "outdated").is_none());
        for vector in ["???", "gIA=", ""] {
            record["vector"] = serde_json::json!(vector);
            fs::write(&path, record.to_string())?;
            assert!(read_analysis(temp.path(), id, version).is_none());
        }
        Ok(())
    }

    #[test]
    fn duplicate_preview_paths_are_ambiguous() -> Result<()> {
        let temp = tempfile::tempdir()?;
        let id = "550E8400-E29B-41D4-A716-446655440000";
        let child = temp.path().join("child");
        fs::create_dir(&child)?;
        fs::write(temp.path().join(format!("{id}{PREVIEW_SUFFIX}")), [])?;
        fs::write(
            child.join(format!("{}{PREVIEW_SUFFIX}", id.to_ascii_lowercase())),
            [],
        )?;
        let mut index = PreviewIndex::new();
        index_previews(temp.path(), &mut index, 3)?;
        assert_eq!(index.get(id), Some(&None));
        Ok(())
    }
}
