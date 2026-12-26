use crate::{
    photo::{FAMILY, Photo, is_asset_id},
    profile::is_date,
    snapshot::Snapshot,
};
use anyhow::{Context, Result, ensure};
use rusqlite::Connection;
use serde::{Deserialize, Serialize};
use std::{
    collections::HashSet,
    fs,
    io::{self, IsTerminal},
    os::unix::fs::DirBuilderExt,
    path::Path,
};

const IDENTITY_FILE: &str = "family.json";
const ROLES: [&str; 3] = ["first adult", "second adult", "child"];

#[derive(Deserialize, Serialize)]
struct Identity {
    library: String,
    people: [String; 3],
}

impl Identity {
    fn validate(&self) -> Result<()> {
        ensure!(
            !self.library.trim().is_empty(),
            "Missing Photos library identity"
        );
        let mut distinct = HashSet::new();
        ensure!(
            self.people
                .iter()
                .all(|id| !id.trim().is_empty() && distinct.insert(id.to_ascii_uppercase())),
            "Family identities are missing or overlap"
        );
        Ok(())
    }
}

fn library_id(db: &Connection) -> Result<String> {
    let mut query = db.prepare("SELECT Z_UUID FROM Z_METADATA LIMIT 2")?;
    let mut rows = query.query([])?;
    let uuid: String = rows
        .next()?
        .context("Missing Photos library identity")?
        .get(0)?;
    ensure!(
        !uuid.trim().is_empty() && rows.next()?.is_none(),
        "Invalid or ambiguous Photos library identity"
    );
    Ok(uuid)
}

pub fn setup(library: &Path, state: &Path) -> Result<()> {
    let stdin = io::stdin();
    ensure!(stdin.is_terminal(), "Run setup in a private terminal");
    fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(state)?;
    let file = state.join(IDENTITY_FILE);
    ensure!(!file.try_exists()?, "This library is already configured");

    let snapshot = Snapshot::open(library, state)?;
    let library = library_id(&snapshot.db)?;
    let mut people = [const { String::new() }; 3];
    let mut query = snapshot.db.prepare(
        "SELECT zpersonuuid FROM zperson
         WHERE zmergetargetperson IS NULL AND (zdisplayname=?1 OR zfullname=?1) LIMIT 2",
    )?;
    for (role, id) in ROLES.into_iter().zip(&mut people) {
        eprintln!("Enter the exact confirmed Photos display name for the {role}");
        let mut name = String::new();
        stdin.read_line(&mut name)?;
        let name = name.trim();
        ensure!(!name.is_empty(), "A confirmed name is required");
        let mut rows = query.query([name])?;
        *id = rows
            .next()?
            .context("Confirm unique named collections in Photos first")?
            .get(0)?;
        ensure!(
            rows.next()?.is_none(),
            "Confirm unique named collections in Photos first"
        );
    }

    let identity = Identity { library, people };
    identity.validate()?;
    let mut out = tempfile::NamedTempFile::new_in(state)?;
    serde_json::to_writer(&mut out, &identity)?;
    out.persist_noclobber(file)
        .context("Cannot save family identity settings")?;
    Ok(())
}

pub fn read(library: &Path, state: &Path, reference_album: &str) -> Result<Vec<Photo>> {
    let bytes = fs::read(state.join(IDENTITY_FILE))
        .context("Run setup to configure the family identities")?;
    let identity: Identity = serde_json::from_slice(&bytes).map_err(|error| {
        anyhow::anyhow!(
            "Invalid family identity settings at line {}, column {}",
            error.line(),
            error.column()
        )
    })?;
    identity.validate()?;
    let snapshot = Snapshot::open(library, state)?;
    read_assets(&snapshot.db, &identity, reference_album)
}

fn resolve_people(db: &Connection, identity: &Identity) -> Result<[i64; 3]> {
    ensure!(
        library_id(db)? == identity.library,
        "Library changed. Check family identity settings."
    );
    let mut query = db.prepare(
        "SELECT z_pk FROM zperson WHERE zpersonuuid=?1 AND zmergetargetperson IS NULL
         AND coalesce(nullif(trim(zdisplayname),''), nullif(trim(zfullname),'')) IS NOT NULL LIMIT 2",
    )?;
    let mut people = [0; 3];
    for ((id, person), role) in identity.people.iter().zip(&mut people).zip(ROLES) {
        let mut rows = query.query([id])?;
        *person = rows
            .next()?
            .with_context(|| format!("The configured {role} is missing, unnamed, or merged"))?
            .get(0)?;
        ensure!(rows.next()?.is_none(), "The configured {role} is ambiguous");
    }
    ensure!(
        people[0] != people[1] && people[0] != people[2] && people[1] != people[2],
        "Family identities overlap"
    );
    Ok(people)
}

// Only named associations are aggregated. Coordinates are reduced to bins in SQLite.
const ASSETS: &str = "
WITH named AS (
    SELECT zassetforface AS asset,
        MAX(zpersonforface=?1) + 2*MAX(zpersonforface=?2) + 4*MAX(zpersonforface=?3) AS family,
        MAX(zhassmile=1) AS smile
    FROM zdetectedface
    WHERE zhidden=0 AND zisintrash=0 AND zpersonforface IN (?1,?2,?3)
    GROUP BY zassetforface
)
SELECT a.zuuid,
    date(a.zdatecreated+978307200+coalesce(x.ztimezoneoffset,0),'unixepoch'),
    CAST(a.zdatecreated AS integer), coalesce(n.family,0), a.zfavorite,
    EXISTS(
        SELECT 1 FROM z_34assets b JOIN zgenericalbum g ON b.z_34albums=g.z_pk
        WHERE b.z_3assets=a.z_pk AND g.zkind=2 AND g.ztrashedstate=0 AND g.ztitle=?4
    ),
    coalesce(a.zavalancheuuid,''),
    CASE WHEN a.zlatitude BETWEEN -90 AND 90 THEN CAST(a.zlatitude*20 AS integer) END,
    CASE WHEN a.zlongitude BETWEEN -180 AND 180 THEN CAST(a.zlongitude*20 AS integer) END,
    coalesce(n.smile,0), a.zwidth*a.zheight, a.zadjustmentsstate>0,
    a.zisdetectedscreenshot=1 OR a.zkindsubtype=10
FROM zasset a
LEFT JOIN named n ON n.asset=a.z_pk
LEFT JOIN zadditionalassetattributes x ON x.z_pk=a.zadditionalattributes
LEFT JOIN zcloudmaster m ON m.z_pk=a.zmaster
WHERE a.zbundlescope=0 AND a.zkind=0 AND a.ztrashedstate=0 AND a.zhidden=0 AND a.zvisibilitystate=0
    AND a.zdatecreated IS NOT NULL AND coalesce(m.zoriginalfilename,x.zoriginalfilename,'') NOT LIKE 'Keepsake-%'
ORDER BY a.zdatecreated,a.zuuid";

fn read_assets(db: &Connection, identity: &Identity, reference_album: &str) -> Result<Vec<Photo>> {
    let [first, second, child] = resolve_people(db, identity)?;
    let mut stmt = db.prepare(ASSETS)?;
    let mut rows = stmt.query(rusqlite::params![first, second, child, reference_album])?;
    let mut photos = Vec::new();
    let mut ids = HashSet::new();
    let mut people_seen = 0;
    while let Some(row) = rows.next()? {
        let id: String = row.get(0)?;
        ensure!(is_asset_id(&id), "Invalid Photos asset ID");
        ensure!(
            ids.insert(id.to_ascii_uppercase()),
            "Duplicate Photos asset ID"
        );
        let day: Option<String> = row.get(1)?;
        let day = day
            .filter(|day| is_date(day))
            .context("Invalid Photos capture date")?;
        let people: u8 = row.get(3)?;
        people_seen |= people;
        photos.push(Photo {
            id,
            day,
            time: row.get(2)?,
            people,
            favorite: row.get(4)?,
            album: row.get(5)?,
            burst: row.get(6)?,
            location: row.get::<_, Option<i32>>(7)?.zip(row.get(8)?),
            smile: row.get(9)?,
            pixels: row.get(10)?,
            edited: row.get(11)?,
            screen: row.get(12)?,
            ..Default::default()
        });
    }
    ensure!(
        people_seen == FAMILY,
        "Cannot validate family associations in this catalog"
    );
    Ok(photos)
}
