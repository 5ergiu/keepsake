mod catalog;
mod design;
mod profile;
mod select;
use anyhow::{Context, Result};
use serde_json::json;
use std::{collections::HashSet, fs, path::PathBuf};

fn main() -> Result<()> {
    let state = PathBuf::from(std::env::var("HOME")?).join("Library/Application Support/Keepsake");
    if std::env::args().nth(1).as_deref() == Some("--setup") {
        return catalog::setup(&state);
    }
    let lock = fs::File::create(state.join("scan.lock"))?;
    lock.try_lock().context("Another scan is running")?;
    let profile: profile::Profile = serde_json::from_slice(&fs::read(state.join("profile.json"))?)?;
    profile.validate()?;
    let photos = catalog::scan(&state, &profile)?;
    let groups = select::albums(&photos, &profile);
    let unique: HashSet<_> = groups.values().flatten().map(|p| &p.id).collect();
    let albums: Vec<_> = groups
        .iter()
        .map(
            |(path, list)| json!({"path":path,"ids":list.iter().map(|p|&p.id).collect::<Vec<_>>()}),
        )
        .collect();
    let review: Vec<_> = photos
        .iter()
        .filter(|p| p.day == profile.milestone && !p.has(4))
        .map(|p| &p.id)
        .collect();
    let designs = design::layouts(&groups, profile.designs)?;
    let plan = json!({"photos":photos.len(),"unique":unique.len(),"albums":albums,"designs":designs,"review":review});
    let mut out = tempfile::NamedTempFile::new_in(&state)?;
    serde_json::to_writer(&mut out, &plan)?;
    out.persist(state.join("plan.json"))?;
    Ok(())
}
