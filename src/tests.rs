use super::scan;
use anyhow::Result;
use base64::{Engine, engine::general_purpose::STANDARD};
use rusqlite::{Connection, params};
use serde_json::{Value, json};
use std::{fs, path::Path, time::UNIX_EPOCH};

const SCHEMA: &str = "
CREATE TABLE Z_METADATA (Z_UUID TEXT);
CREATE TABLE zperson (
    z_pk INTEGER PRIMARY KEY, zpersonuuid TEXT, zdisplayname TEXT, zfullname TEXT,
    zmergetargetperson INTEGER
);
CREATE TABLE zdetectedface (
    zassetforface INTEGER, zpersonforface INTEGER, zhassmile INTEGER,
    zhidden INTEGER DEFAULT 0, zisintrash INTEGER DEFAULT 0
);
CREATE TABLE zasset (
    z_pk INTEGER PRIMARY KEY, zuuid TEXT, zdatecreated INTEGER, zfavorite INTEGER DEFAULT 0,
    zavalancheuuid TEXT, zlatitude REAL, zlongitude REAL, zwidth INTEGER DEFAULT 2000,
    zheight INTEGER DEFAULT 2000, zadjustmentsstate INTEGER DEFAULT 0,
    zisdetectedscreenshot INTEGER DEFAULT 0, zkindsubtype INTEGER DEFAULT 0,
    zadditionalattributes INTEGER, zmaster INTEGER, zbundlescope INTEGER DEFAULT 0,
    zkind INTEGER DEFAULT 0, ztrashedstate INTEGER DEFAULT 0, zhidden INTEGER DEFAULT 0,
    zvisibilitystate INTEGER DEFAULT 0
);
CREATE TABLE z_34assets (z_34albums INTEGER, z_3assets INTEGER);
CREATE TABLE zgenericalbum (z_pk INTEGER, zkind INTEGER, ztrashedstate INTEGER, ztitle TEXT);
CREATE TABLE zadditionalassetattributes (z_pk INTEGER, ztimezoneoffset INTEGER, zoriginalfilename TEXT);
CREATE TABLE zcloudmaster (z_pk INTEGER, zoriginalfilename TEXT);
INSERT INTO Z_METADATA VALUES ('test-library');
INSERT INTO zperson VALUES
    (1, 'person-1', 'Person one', NULL, NULL),
    (2, 'person-2', '', 'Person two', NULL),
    (3, 'person-3', 'Person three', NULL, NULL);";

fn save_preview(path: &Path, cache: &Path, id: &str, position: usize) -> Result<()> {
    let preview = path.join(format!("{id}_4_5005_c.jpeg"));
    // The local analyzer is never called because each synthetic preview already has a cache entry.
    fs::write(&preview, b"synthetic preview")?;
    let metadata = fs::metadata(preview)?;
    let modified = metadata.modified()?.duration_since(UNIX_EPOCH)?.as_secs();
    let version = format!("1-{}-{modified}", metadata.len());
    let mut feature = [128_u8; 4];
    feature[position] = 255;
    fs::write(
        cache.join(format!("{id}.json")),
        json!({
            "version":version, "vector":STANDARD.encode(feature), "aspect":1.0,
            "beauty":0.0, "detail":0.0, "exposure":0.0, "quality":0.0,
            "boxes":[], "utility":false, "document":false, "festive":false
        })
        .to_string(),
    )?;
    Ok(())
}

#[test]
fn cached_scan_is_repeatable_and_keeps_last_plan_after_catalog_errors() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let library = temp.path().join("library");
    let database = library.join("database");
    let previews = library.join("resources/derivatives");
    let state = temp.path().join("state");
    let cache = state.join("cache");
    for path in [&database, &previews, &cache] {
        fs::create_dir_all(path)?;
    }
    let db = Connection::open(database.join("Photos.sqlite"))?;
    db.execute_batch(SCHEMA)?;
    let photos = [
        (1, 0, 1, 0),
        (2, 86_400, 2, 0),
        (3, 86_600, 3, 0),
        (4, 600, 3, 0), // The child association predates the milestone.
        (5, 800, 1, 1), // Hidden and intentionally missing a preview.
    ];
    let id = |index| format!("550E8400-E29B-41D4-A716-44665544000{index}");
    for (index, time, person, hidden) in photos {
        let asset_id = id(index);
        db.execute(
            "INSERT INTO zasset(z_pk, zuuid, zdatecreated, zhidden) VALUES (?1, ?2, ?3, ?4)",
            params![index, asset_id, time, hidden],
        )?;
        db.execute(
            "INSERT INTO zdetectedface(zassetforface, zpersonforface) VALUES (?1, ?2)",
            params![index, person],
        )?;
        if hidden == 0 {
            save_preview(&previews, &cache, &asset_id, (index - 1) as usize)?;
        }
    }
    fs::write(
        state.join("family.json"),
        r#"{"library":"test-library","people":["person-1","person-2","person-3"]}"#,
    )?;
    fs::write(
        state.join("profile.json"),
        json!({
            "milestone":"2001-01-02", "through":"2001-01-03", "reference_album":"Reference",
            "rules":[{"path":"Test/Selection", "kind":"family", "limit":9, "per_day":2}]
        })
        .to_string(),
    )?;

    scan(&library, &state, None)?;
    let plan_path = state.join("plan.json");
    let first = fs::read(&plan_path)?;
    assert_eq!(
        serde_json::from_slice::<Value>(&first)?,
        json!({
            "albums":[{"path":"Test/Selection", "ids":[id(1), id(2), id(3)]}],
            "designs":[], "photos":4, "unique":3, "review":[id(2)]
        })
    );
    scan(&library, &state, None)?;
    assert_eq!(fs::read(&plan_path)?, first);

    db.execute_batch("UPDATE zperson SET zmergetargetperson=2 WHERE z_pk=3")?;
    let stale = scan(&library, &state, None).unwrap_err();
    assert!(format!("{stale:#}").contains("configured child"));
    db.execute_batch("UPDATE zperson SET zmergetargetperson=NULL WHERE z_pk=3")?;
    db.execute_batch(
        "UPDATE zasset SET zuuid=(SELECT lower(zuuid) FROM zasset WHERE z_pk=1) WHERE z_pk=2",
    )?;
    let duplicate = scan(&library, &state, None).unwrap_err();
    assert!(format!("{duplicate:#}").contains("Duplicate Photos asset ID"));
    db.execute(
        "UPDATE zasset SET zuuid=?1, zdatecreated=9223372036854775807 WHERE z_pk=2",
        [id(2)],
    )?;
    let malformed = scan(&library, &state, None).unwrap_err();
    assert!(format!("{malformed:#}").contains("Invalid Photos capture date"));
    assert_eq!(fs::read(&plan_path)?, first);
    Ok(())
}
