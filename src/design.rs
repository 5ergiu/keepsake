use crate::{catalog::Photo, select::Groups};
use anyhow::{Context, Result, ensure};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::HashSet;
type Rect = [f64; 4];

#[derive(Serialize)]
pub struct Frame {
    id: String,
    rect: Rect,
    version: String,
}
#[derive(Serialize, Deserialize)]
pub struct Label {
    text: String,
    font: String,
    size: f64,
    tracking: f64,
    color: String,
    rect: Rect,
}
#[derive(Serialize)]
pub struct Design {
    name: String,
    key: String,
    width: i32,
    height: i32,
    background: String,
    frames: Vec<Frame>,
    labels: Vec<Label>,
    rules: Vec<Rect>,
    ink: String,
    wallpaper: bool,
}
impl Design {
    fn finish(mut self) -> Result<Self> {
        let mut regions: Vec<Rect> = vec![];
        for &r in self
            .frames
            .iter()
            .map(|f| &f.rect)
            .chain(self.labels.iter().map(|l| &l.rect))
            .chain(&self.rules)
        {
            ensure!(
                r[0] >= 0.
                    && r[1] >= 0.
                    && r[2] > 0.
                    && r[3] > 0.
                    && r[0] + r[2] <= self.width as f64
                    && r[1] + r[3] <= self.height as f64,
                "Layout outside {}",
                self.name
            );
            for b in &regions {
                ensure!(
                    r[0] + r[2] <= b[0]
                        || b[0] + b[2] <= r[0]
                        || r[1] + r[3] <= b[1]
                        || b[1] + b[3] <= r[1],
                    "Layout overlap in {}",
                    self.name
                );
            }
            regions.push(r);
        }
        self.key = format!("{:x}", Sha256::digest(serde_json::to_vec(&self)?))[..16].to_owned();
        Ok(self)
    }
    fn add(
        &mut self,
        pool: &[&Photo],
        r: Rect,
        used: &mut HashSet<String>,
        faces: usize,
    ) -> Result<()> {
        let cost = |p: &&Photo| {
            let mismatch = (p.v.aspect / (r[2] / r[3])).ln().abs();
            let distinct = if used.contains(&p.id) { 0.22 } else { 0. };
            let pixels = (p.pixels as f64 / 1e7).min(1.);
            p.score() - mismatch * 0.47 - distinct + pixels * 0.16
                - if p.v.boxes.len() != faces { 0.18 } else { 0. }
        };
        let p = pool
            .iter()
            .filter(|p| {
                p.safe()
                    && !p.v.utility
                    && p.pixels > 900_000
                    && !p.v.boxes.is_empty()
                    && !self.frames.iter().any(|f| f.id == p.id)
            })
            .max_by(|a, b| cost(a).total_cmp(&cost(b)))
            .with_context(|| format!("Insufficient portraits for {}", self.name))?;
        used.insert(p.id.clone());
        self.frames.push(Frame {
            id: p.id.clone(),
            rect: r,
            version: p.v.version.clone(),
        });
        Ok(())
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Template {
    name: String,
    width: i32,
    height: i32,
    background: String,
    ink: String,
    frames: Vec<Slot>,
    labels: Vec<Label>,
    rules: Vec<Rect>,
    wallpaper: bool,
    album: String,
    faces: usize,
    #[serde(default)]
    festive: bool,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Slot {
    rect: Rect,
    prefix: Option<String>,
    exact: Option<u8>,
}

pub fn layouts(groups: &Groups, templates: Vec<Template>) -> Result<Vec<Design>> {
    let mut all = vec![];
    let mut used = HashSet::new();
    let mut names = HashSet::new();
    for t in templates {
        ensure!(
            !t.name.is_empty()
                && t.name
                    .chars()
                    .all(|c| c.is_alphanumeric() || c == '-' || c == '_')
                && names.insert(t.name.clone()),
            "Use unique edition filenames with no spaces or punctuation"
        );
        ensure!(
            (1..=8000).contains(&t.width) && (1..=8000).contains(&t.height) && !t.frames.is_empty(),
            "Invalid canvas size or empty design"
        );
        let mut d = Design {
            name: t.name,
            key: String::new(),
            width: t.width,
            height: t.height,
            background: t.background,
            ink: t.ink,
            frames: vec![],
            labels: t.labels,
            rules: t.rules,
            wallpaper: t.wallpaper,
        };
        let Some(album) = groups.get(&t.album) else {
            continue;
        };
        for slot in &t.frames {
            let candidates: Vec<_> = album
                .iter()
                .copied()
                .filter(|p| {
                    (!t.festive || p.v.festive)
                        && slot.prefix.as_ref().is_none_or(|s| p.day.starts_with(s))
                        && slot.exact.is_none_or(|mask| p.people == mask)
                })
                .collect();
            if d.add(&candidates, slot.rect, &mut used, t.faces).is_err() {
                break;
            }
        }
        if d.frames.len() == t.frames.len() {
            all.push(d.finish()?);
        }
    }
    Ok(all)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::catalog::Visual;
    #[test]
    fn synthetic_templates_are_valid_and_stable() {
        let load = || {
            serde_json::from_str::<crate::profile::Profile>(include_str!("../example.json"))
                .unwrap()
        };
        let p = load();
        let pool: Vec<_> = (0..12)
            .map(|i| {
                let mut photo = Photo {
                    id: format!("sample-{i}"),
                    day: if i < 6 {
                        format!("2010-{:02}-01", i + 1)
                    } else {
                        format!("{}-03-01", 2001 + i)
                    },
                    people: 4,
                    pixels: 12000000,
                    ..Default::default()
                };
                let mut v = Visual::default();
                v.aspect = 0.75;
                v.festive = true;
                v.boxes.push([0.3, 0.2, 0.2, 0.2]);
                photo.v = v;
                photo
            })
            .collect();
        let mut groups = Groups::new();
        for r in p.rules {
            groups.insert(r.path, pool.iter().collect());
        }
        let first = layouts(&groups, p.designs).unwrap();
        let second = layouts(&groups, load().designs).unwrap();
        assert_eq!(first.len(), 10);
        let fixture =
            serde_json::json!({"albums":[],"designs":first,"photos":12,"unique":12,"review":[]});
        assert_eq!(fixture["designs"], serde_json::to_value(second).unwrap());
        if let Ok(path) = std::env::var("KEEPSAKE_TEST_FIXTURE") {
            std::fs::write(path, fixture.to_string()).unwrap();
        }
    }
}
