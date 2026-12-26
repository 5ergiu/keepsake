use crate::{photo::Photo, profile::is_date_prefix, select::Groups};
use anyhow::{Result, ensure};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::{BTreeSet, HashSet};
type Rect = [f64; 4];

#[derive(Serialize)]
pub struct Frame {
    id: String,
    rect: Rect,
    version: String,
}
#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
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
        self.key = format!("{:x}", Sha256::digest(serde_json::to_vec(&self)?))[..16].to_owned();
        Ok(self)
    }
    fn add<'a>(
        &mut self,
        pool: impl Iterator<Item = &'a Photo>,
        r: Rect,
        used: &mut HashSet<String>,
        faces: usize,
    ) -> Option<()> {
        let cost = |p: &&Photo| {
            let mismatch = (p.v.aspect / (r[2] / r[3])).ln().abs();
            let distinct = if used.contains(&p.id) { 0.22 } else { 0. };
            let pixels = (p.pixels as f64 / 1e7).min(1.);
            p.score() - mismatch * 0.47 - distinct + pixels * 0.16
                - if p.v.boxes.len() != faces { 0.18 } else { 0. }
        };
        let p = pool
            .filter(|p| {
                p.safe()
                    && !p.v.utility
                    && p.pixels > 900_000
                    && !p.v.boxes.is_empty()
                    && !self.frames.iter().any(|f| f.id == p.id)
            })
            .max_by(|a, b| cost(a).total_cmp(&cost(b)))?;
        used.insert(p.id.clone());
        self.frames.push(Frame {
            id: p.id.clone(),
            rect: r,
            version: p.v.version.clone(),
        });
        Some(())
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

pub fn validate_templates(templates: &[Template], albums: &BTreeSet<&str>) -> Result<()> {
    let mut names = HashSet::new();
    for template in templates {
        ensure!(
            !template.name.is_empty()
                && template
                    .name
                    .chars()
                    .all(|c| c.is_alphanumeric() || c == '-' || c == '_')
                && names.insert(&template.name),
            "Use unique edition filenames with no spaces or punctuation"
        );
        ensure!(
            albums.contains(template.album.as_str()),
            "A design refers to an unknown album rule"
        );
        template.validate()?;
    }
    Ok(())
}

impl Template {
    fn validate(&self) -> Result<()> {
        ensure!(
            (1..=8000).contains(&self.width)
                && (1..=8000).contains(&self.height)
                && !self.frames.is_empty(),
            "Invalid canvas size or empty design"
        );
        ensure!(
            is_color(&self.background) && is_color(&self.ink),
            "Use six hexadecimal digits for design colors"
        );
        for slot in &self.frames {
            ensure!(
                slot.exact.is_none_or(|mask| mask <= crate::photo::FAMILY),
                "Invalid design people mask"
            );
            ensure!(
                slot.prefix.as_deref().is_none_or(is_date_prefix),
                "Invalid design date prefix"
            );
        }
        for label in &self.labels {
            ensure!(
                label.size > 0.0 && !label.font.trim().is_empty() && is_color(&label.color),
                "Invalid design label font, size or color"
            );
        }
        let mut occupied: Vec<Rect> = Vec::new();
        for &rect in self
            .frames
            .iter()
            .map(|slot| &slot.rect)
            .chain(self.labels.iter().map(|label| &label.rect))
            .chain(&self.rules)
        {
            let [x, y, width, height] = rect;
            ensure!(
                x >= 0.0
                    && y >= 0.0
                    && width > 0.0
                    && height > 0.0
                    && x + width <= f64::from(self.width)
                    && y + height <= f64::from(self.height),
                "A design element falls outside its canvas"
            );
            for &[left, top, other_width, other_height] in &occupied {
                ensure!(
                    x + width <= left
                        || left + other_width <= x
                        || y + height <= top
                        || top + other_height <= y,
                    "Design elements overlap"
                );
            }
            occupied.push(rect);
        }
        Ok(())
    }
}

fn is_color(value: &str) -> bool {
    value.len() == 6 && value.bytes().all(|byte| byte.is_ascii_hexdigit())
}

pub fn layouts(groups: &Groups, templates: Vec<Template>) -> Result<Vec<Design>> {
    let mut all = Vec::new();
    let mut used = HashSet::new();
    for t in templates {
        let Some(album) = groups.get(&t.album) else {
            continue;
        };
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
        for slot in &t.frames {
            let candidates = album.iter().copied().filter(|p| {
                (!t.festive || p.v.festive)
                    && slot.prefix.as_ref().is_none_or(|s| p.day.starts_with(s))
                    && slot.exact.is_none_or(|mask| p.people == mask)
            });
            // Preserve the established reuse penalty for slots in template order.
            if d.add(candidates, slot.rect, &mut used, t.faces).is_none() {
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
    use crate::photo::Visual;
    #[test]
    fn synthetic_templates_are_valid_and_stable() {
        let load = || {
            serde_json::from_str::<crate::profile::Profile>(include_str!(
                "../examples/profile.json"
            ))
            .unwrap()
        };
        let p = load();
        p.validate().unwrap();
        let pool: Vec<_> = (0..12)
            .map(|i| Photo {
                id: format!("sample-{i}"),
                day: if i < 6 {
                    format!("2010-{:02}-01", i + 1)
                } else {
                    format!("{}-03-01", 2001 + i)
                },
                people: 4,
                pixels: 12_000_000,
                v: Visual {
                    aspect: 0.75,
                    festive: true,
                    boxes: vec![[0.3, 0.2, 0.2, 0.2]],
                    ..Default::default()
                },
                ..Default::default()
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
