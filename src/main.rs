mod cache;
mod catalog;
mod design;
mod photo;
mod plan;
mod profile;
mod select;
mod snapshot;
mod stories;

#[cfg(test)]
mod tests;

use anyhow::{Context, Result};
use std::{
    env,
    fs::OpenOptions,
    os::unix::fs::OpenOptionsExt,
    path::{Path, PathBuf},
};

fn main() -> Result<()> {
    let home = PathBuf::from(env::var_os("HOME").context("HOME is not set")?);
    let state = home.join("Library/Application Support/Keepsake");
    let library = home.join("Pictures/Photos Library.photoslibrary");
    if env::args_os()
        .nth(1)
        .as_deref()
        .is_some_and(|arg| arg == "--setup")
    {
        return catalog::setup(&library, &state);
    }
    let args: Vec<_> = env::args().skip(1).collect();
    let window = match args.as_slice() {
        [] => None,
        [flag, from, until]
            if flag == "--stories"
                && profile::is_date(from)
                && profile::is_date(until)
                && from.ends_with("-01")
                && until.ends_with("-01")
                && from <= until =>
        {
            Some((from.as_str(), until.as_str()))
        }
        _ => anyhow::bail!("Expected --stories FROM UNTIL with first-of-month dates"),
    };
    scan(&library, &state, window)
}

fn scan(library: &Path, state: &Path, window: Option<(&str, &str)>) -> Result<()> {
    let lock = OpenOptions::new()
        .create(true)
        .write(true)
        .truncate(false)
        .mode(0o600)
        .open(state.join("scan.lock"))
        .context("Cannot open the Keepsake state directory or scan lock")?;
    lock.try_lock().context("Another scan is running")?;

    let profile = profile::Profile::load(state)?;
    let photos = catalog::read(library, state, &profile.reference_album)
        .context("Cannot read the local Photos snapshot. Check the library or macOS version.")?;
    let photos = cache::analyze(library, state, photos, &profile)?;
    plan::Plan::build(&photos, profile, window)?.save(state)
}
