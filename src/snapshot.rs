use anyhow::{Context, Result, ensure};
use rusqlite::{Connection, OpenFlags};
use std::{
    fs::{self, File, Metadata, OpenOptions, Permissions},
    io::{self, ErrorKind, Read},
    os::unix::fs::{MetadataExt, OpenOptionsExt, PermissionsExt},
    path::Path,
    time::SystemTime,
};

const DATABASE: &str = "Photos.sqlite";
const JOURNAL: &str = "Photos.sqlite-wal";
const CATALOG_CHANGED: &str = "Photos changed during the scan. Retry when syncing finishes.";

#[derive(Debug, PartialEq, Eq)]
pub struct FileStamp {
    pub size: u64,
    pub modified: SystemTime,
    device: u64,
    inode: u64,
    changed: (i64, i64),
}

impl FileStamp {
    pub fn read(path: &Path) -> io::Result<Option<Self>> {
        match fs::symlink_metadata(path) {
            Ok(metadata) => Self::from_metadata(&metadata).map(Some),
            Err(error) if error.kind() == ErrorKind::NotFound => Ok(None),
            Err(error) => Err(error),
        }
    }

    fn from_metadata(metadata: &Metadata) -> io::Result<Self> {
        if !metadata.is_file() {
            return Err(io::Error::other("Expected a regular file"));
        }
        Ok(Self {
            size: metadata.len(),
            modified: metadata.modified()?,
            device: metadata.dev(),
            inode: metadata.ino(),
            changed: (metadata.ctime(), metadata.ctime_nsec()),
        })
    }
}

pub struct Snapshot {
    // SQLite must close before the temporary files are removed.
    pub db: Connection,
    _directory: tempfile::TempDir,
}

impl Snapshot {
    pub fn open(library: &Path, state: &Path) -> Result<Self> {
        let source = library.join("database");
        let database = source.join(DATABASE);
        let journal = source.join(JOURNAL);
        let read_stamp =
            || -> Result<_> { Ok((FileStamp::read(&database)?, FileStamp::read(&journal)?)) };
        let before = read_stamp()?;
        let database_stamp = before.0.as_ref().context("Photos catalog is missing")?;
        let directory = tempfile::Builder::new()
            .prefix("snapshot-")
            .permissions(Permissions::from_mode(0o700))
            .tempdir_in(state)?;

        let copied_database = directory.path().join(DATABASE);
        copy_file(&database, &copied_database, database_stamp)?;
        if let Some(stamp) = &before.1 {
            copy_file(&journal, &directory.path().join(JOURNAL), stamp)?;
        }
        ensure!(read_stamp()? == before, CATALOG_CHANGED);

        let db = Connection::open_with_flags(copied_database, OpenFlags::SQLITE_OPEN_READ_ONLY)?;
        db.execute_batch("PRAGMA query_only=ON; PRAGMA temp_store=MEMORY;")?;
        Ok(Self {
            db,
            _directory: directory,
        })
    }
}

fn copy_file(source: &Path, destination: &Path, stamp: &FileStamp) -> Result<()> {
    let input = File::open(source)?;
    ensure!(
        FileStamp::from_metadata(&input.metadata()?)? == *stamp,
        CATALOG_CHANGED
    );
    let mut output = OpenOptions::new()
        .create_new(true)
        .write(true)
        .mode(0o600)
        .open(destination)?;
    let copied = io::copy(&mut input.take(stamp.size), &mut output)?;
    ensure!(copied == stamp.size, CATALOG_CHANGED);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn snapshot_includes_wal_without_changing_the_source() -> Result<()> {
        let library = tempfile::tempdir()?;
        let state = tempfile::tempdir()?;
        let database = library.path().join("database");
        fs::create_dir(&database)?;
        let original = Connection::open(database.join(DATABASE))?;
        original.execute_batch(
            "PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0;
             CREATE TABLE samples (value INTEGER); INSERT INTO samples VALUES (42);",
        )?;
        let journal = database.join(JOURNAL);
        let wal_before = fs::read(&journal)?;
        assert!(!wal_before.is_empty());

        let snapshot = Snapshot::open(library.path(), state.path())?;
        let value: i64 = snapshot
            .db
            .query_row("SELECT value FROM samples", [], |row| row.get(0))?;
        assert_eq!(value, 42);
        assert!(snapshot.db.execute_batch("DELETE FROM samples").is_err());
        let directory = snapshot._directory.path().to_owned();
        assert_eq!(fs::metadata(&directory)?.mode() & 0o077, 0);
        assert_eq!(fs::metadata(directory.join(DATABASE))?.mode() & 0o077, 0);
        drop(snapshot);
        assert!(!directory.exists());
        assert_eq!(fs::read(journal)?, wal_before);
        Ok(())
    }
}
