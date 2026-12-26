use anyhow::{Context, Result, ensure};
use base64::{Engine, engine::general_purpose::STANDARD};
use rusqlite::{Connection, OpenFlags};
use serde::Deserialize;
use std::{
    collections::HashMap,
    fs,
    io::Write,
    path::{Path, PathBuf},
    process::{Command, Stdio},
    time::UNIX_EPOCH,
};

#[derive(Deserialize)]
struct Identity {
    library: String,
    people: [String; 3],
}
#[derive(Deserialize, Default)]
pub struct Visual {
    pub version: String,
    pub beauty: f64,
    pub detail: f64,
    pub exposure: f64,
    pub quality: f64,
    pub boxes: Vec<[f64; 4]>,
    pub aspect: f64,
    pub utility: bool,
    pub document: bool,
    pub festive: bool,
    vector: String,
}
#[derive(Default)]
pub struct Photo {
    pub id: String,
    pub day: String,
    pub time: i64,
    pub people: u8,
    pub favorite: bool,
    pub album: bool,
    pub burst: String,
    pub location: Option<(i32, i32)>,
    pub smile: bool,
    pub pixels: i64,
    pub edited: bool,
    pub screen: bool,
    pub milestone: bool,
    pub conflict: bool,
    pub v: Visual,
    pub feature: Vec<f32>,
}

fn snapshot(root: &Path, state: &Path) -> Result<(tempfile::TempDir, Connection)> {
    let temp = tempfile::Builder::new()
        .prefix("snapshot-")
        .tempdir_in(state)?;
    let files = ["Photos.sqlite", "Photos.sqlite-wal"];
    let stamp = || -> Result<_> {
        files
            .iter()
            .map(|name| {
                let p = root.join("database").join(name);
                if !p.try_exists()? {
                    return Ok(None);
                }
                let meta = p.metadata()?;
                Ok(Some((meta.len(), meta.modified()?)))
            })
            .collect::<Result<Vec<_>>>()
    };
    let before = stamp()?;
    for (i, name) in files.iter().enumerate() {
        if before[i].is_some() {
            fs::copy(root.join("database").join(name), temp.path().join(name))?;
        }
    }
    ensure!(
        stamp()? == before,
        "Photos is syncing. Please try again in a minute."
    );
    let db =
        Connection::open_with_flags(temp.path().join(files[0]), OpenFlags::SQLITE_OPEN_READ_ONLY)?;
    db.execute_batch("PRAGMA query_only=ON; PRAGMA temp_store=MEMORY;")?;

    Ok((temp, db))
}

pub fn setup(state: &Path) -> Result<()> {
    use std::io::IsTerminal;
    use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
    ensure!(
        std::io::stdin().is_terminal(),
        "Run setup in a private terminal"
    );
    fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(state)?;
    let file = state.join("family.json");
    ensure!(!file.try_exists()?, "This library is already configured");
    let root = PathBuf::from(std::env::var("HOME")?).join("Pictures/Photos Library.photoslibrary");
    let (_snapshot, db) = snapshot(&root, state)?;
    let library: String = db.query_row("SELECT Z_UUID FROM Z_METADATA", [], |row| row.get(0))?;
    let mut ids = Vec::new();
    for role in ["first adult", "second adult", "child"] {
        eprintln!("Enter the exact confirmed Photos display name for the {role}");
        let mut name = String::new();
        std::io::stdin().read_line(&mut name)?;
        let name = name.trim();
        ensure!(!name.is_empty(), "A confirmed name is required");
        let mut query=db.prepare("SELECT zpersonuuid FROM zperson WHERE zmergetargetperson IS NULL AND (zdisplayname=?1 OR zfullname=?1)")?;
        let matches = query
            .query_map([name], |r| r.get::<_, String>(0))?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        ensure!(
            matches.len() == 1 && !ids.contains(&matches[0]),
            "Confirm unique named collections in Photos first"
        );
        ids.push(matches[0].clone());
    }
    let mut out = fs::OpenOptions::new()
        .mode(0o600)
        .create_new(true)
        .write(true)
        .open(file)?;
    serde_json::to_writer(
        &mut out,
        &serde_json::json!({"library":library,"people":ids}),
    )?;
    Ok(())
}

fn read_snapshot(
    root: &Path,
    state: &Path,
    profile: &crate::profile::Profile,
) -> Result<Vec<Photo>> {
    let cfg: Identity = serde_json::from_slice(&fs::read(state.join("family.json"))?)?;
    let (_snapshot, db) = snapshot(root, state)?;
    let uuid: String = db.query_row("SELECT Z_UUID FROM Z_METADATA", [], |r| r.get(0))?;
    ensure!(
        uuid == cfg.library,
        "Library changed. Check family identity settings."
    );
    let mut people = Vec::new();
    for id in cfg.people {
        let pk:i64=db.query_row("select z_pk from zperson where zpersonuuid=? and zmergetargetperson is null and length(coalesce(zdisplayname,zfullname,''))>0",[id],|r|r.get(0)).context("A named person was removed or merged")?;
        ensure!(!people.contains(&pk), "Family identities overlap");
        people.push(pk);
    }
    // Bind named associations only. Do not fetch faceprints, contacts, captions or precise coordinates.
    let mut stmt=db.prepare("WITH named AS (
 SELECT zassetforface AS asset,MAX(zpersonforface=?1)+2*MAX(zpersonforface=?2)+4*MAX(zpersonforface=?3) AS family,
 MAX(zhassmile=1) AS smile FROM zdetectedface
 WHERE zhidden=0 AND zisintrash=0 AND zpersonforface IN (?1,?2,?3) GROUP BY 1)
 SELECT a.zuuid,date(a.zdatecreated+978307200+coalesce(x.ztimezoneoffset,0),'unixepoch'),
 CAST(a.zdatecreated AS integer),coalesce(n.family,0),a.zfavorite,
 EXISTS(SELECT 1 FROM z_34assets b JOIN zgenericalbum g ON b.z_34albums=g.z_pk WHERE b.z_3assets=a.z_pk AND g.zkind=2 AND g.ztrashedstate=0 AND g.ztitle=?4),
 coalesce(a.zavalancheuuid,''),CASE WHEN a.zlatitude BETWEEN -90 AND 90 THEN CAST(a.zlatitude*20 AS integer) END,
 CASE WHEN a.zlongitude BETWEEN -180 AND 180 THEN CAST(a.zlongitude*20 AS integer) END,
 coalesce(n.smile,0),a.zwidth*a.zheight,a.zadjustmentsstate>0,a.zisdetectedscreenshot=1 OR a.zkindsubtype=10
 FROM zasset a LEFT JOIN named n ON n.asset=a.z_pk
 LEFT JOIN zadditionalassetattributes x ON x.z_pk=a.zadditionalattributes
 LEFT JOIN zcloudmaster m ON m.z_pk=a.zmaster
 WHERE a.zbundlescope=0 AND a.zkind=0 AND a.ztrashedstate=0 AND a.zhidden=0 AND a.zvisibilitystate=0
 AND a.zdatecreated IS NOT NULL AND coalesce(m.zoriginalfilename,x.zoriginalfilename,'') NOT LIKE 'Keepsake-%'
 ORDER BY a.zdatecreated,a.zuuid")?;
    let photos = stmt
        .query_map(
            rusqlite::params![people[0], people[1], people[2], profile.reference_album],
            |r| {
                Ok(Photo {
                    id: r.get(0)?,
                    day: r.get(1)?,
                    time: r.get(2)?,
                    people: r.get(3)?,
                    favorite: r.get(4)?,
                    album: r.get(5)?,
                    burst: r.get(6)?,
                    location: r.get::<_, Option<i32>>(7)?.zip(r.get(8)?),
                    smile: r.get(9)?,
                    pixels: r.get(10)?,
                    edited: r.get(11)?,
                    screen: r.get(12)?,
                    ..Default::default()
                })
            },
        )?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    ensure!(
        photos.iter().fold(0, |mask, p| mask | p.people) == 7,
        "Cannot validate family associations in this catalog"
    );
    Ok(photos)
}
fn previews(dir: &Path, map: &mut HashMap<String, PathBuf>, depth: u8) -> Result<()> {
    for entry in fs::read_dir(dir)? {
        let e = entry?;
        if depth > 0 && e.file_type()?.is_dir() {
            previews(&e.path(), map, depth - 1)?;
        } else if e.file_type()?.is_file()
            && let Some(s) = e
                .file_name()
                .to_str()
                .and_then(|s| s.strip_suffix("_4_5005_c.jpeg"))
        {
            map.insert(s.to_uppercase(), e.path());
        }
    }
    Ok(())
}

pub fn scan(state: &Path, profile: &crate::profile::Profile) -> Result<Vec<Photo>> {
    let root = PathBuf::from(std::env::var("HOME")?).join("Pictures/Photos Library.photoslibrary");
    let cache = state.join("cache");
    fs::create_dir_all(&cache)?;
    let mut photos = read_snapshot(&root, state, profile)
        .context("Cannot read the local Photos snapshot. Check the library or macOS version.")?;
    let mut map = HashMap::new();
    previews(&root.join("resources/derivatives"), &mut map, 3)?;
    let mut work = Vec::new();
    let mut current = HashMap::new();
    for p in &photos {
        ensure!(
            p.id.len() == 36 && p.id.bytes().all(|c| c.is_ascii_hexdigit() || c == b'-'),
            "Invalid asset ID"
        );
        if let Some(path) = map.get(&p.id.to_uppercase()) {
            let m = path.metadata()?;
            let version = format!(
                "1-{}-{}",
                m.len(),
                m.modified()?.duration_since(UNIX_EPOCH)?.as_secs()
            );
            let valid = fs::read(cache.join(format!("{}.json", p.id)))
                .ok()
                .and_then(|b| serde_json::from_slice::<Visual>(&b).ok())
                .is_some_and(|v| v.version == version);
            if !valid {
                work.push(serde_json::json!({"id":p.id,"version":version,"path":path}));
            }
            current.insert(p.id.clone(), version);
        }
    }
    if !work.is_empty() {
        let helper = std::env::current_exe()?.with_file_name("Analyze");
        let mut child = Command::new(helper)
            .arg(&cache)
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .spawn()?;
        let mut pipe = child.stdin.take().context("No input stream")?;
        for row in &work {
            writeln!(pipe, "{row}")?;
        }
        drop(pipe);
        ensure!(child.wait()?.success(), "Vision analysis failed");
    }
    let total = photos.len();
    photos.retain_mut(|p| {
        let Ok(bytes) = fs::read(cache.join(format!("{}.json", p.id))) else {
            return false;
        };
        let Ok(mut v) = serde_json::from_slice::<Visual>(&bytes) else {
            return false;
        };
        if current.get(&p.id) != Some(&v.version) {
            return false;
        }
        let Ok(data) = STANDARD.decode(&v.vector) else {
            return false;
        };
        let norm = data
            .iter()
            .map(|&x| (f32::from(x) - 128.).powi(2))
            .sum::<f32>()
            .sqrt();
        if norm == 0. {
            return false;
        }
        p.feature = data
            .into_iter()
            .map(|x| (f32::from(x) - 128.) / norm)
            .collect();
        v.vector.clear();
        p.conflict = p.people & 4 != 0 && p.day < profile.milestone;
        p.milestone = p.day >= profile.milestone && p.day <= profile.through;
        p.v = v;
        true
    });
    ensure!(
        photos.len() * 100 >= total * 95,
        "Too few cached previews. Waiting for Photos to finish syncing."
    );
    eprintln!(
        "{} analyzed, {} refreshed, {} deferred",
        photos.len(),
        work.len(),
        total - photos.len()
    );
    Ok(photos)
}
