use crate::{
    design::{Template, validate_templates},
    photo::FAMILY,
};
use anyhow::{Context, Result, ensure};
use serde::Deserialize;
use std::{collections::BTreeSet, fs, path::Path};

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Profile {
    #[serde(default = "enabled")]
    pub automatic_stories: bool,
    pub milestone: String,
    pub through: String,
    pub reference_album: String,
    pub rules: Vec<Rule>,
    #[serde(default)]
    pub designs: Vec<Template>,
}

#[derive(Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Kind {
    Exact,
    Include,
    Family,
    Portrait,
    Expression,
    Location,
    Highlights,
    Monthly,
    Holiday,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Rule {
    pub path: String,
    pub limit: usize,
    pub per_day: usize,
    pub kind: Kind,
    #[serde(default)]
    pub people: u8,
    pub start: Option<String>,
    pub end: Option<String>,
}

fn enabled() -> bool {
    true
}

impl Profile {
    pub fn load(state: &Path) -> Result<Self> {
        let bytes = fs::read(state.join("profile.json")).context("Cannot read profile.json")?;
        // Avoid including values from a private profile in errors captured by launchd.
        let profile: Self = serde_json::from_slice(&bytes).map_err(|error| {
            anyhow::anyhow!(
                "Invalid profile.json at line {}, column {}",
                error.line(),
                error.column()
            )
        })?;
        profile.validate()?;
        Ok(profile)
    }

    pub fn validate(&self) -> Result<()> {
        ensure!(
            is_date(&self.milestone) && is_date(&self.through) && self.through >= self.milestone,
            "Invalid milestone window. Use valid YYYY-MM-DD dates in order."
        );
        let mut paths = BTreeSet::new();
        for (index, rule) in self.rules.iter().enumerate() {
            let rule_number = index + 1;
            ensure!(
                is_album_path(&rule.path) && paths.insert(rule.path.as_str()),
                "Album rule {rule_number} needs a unique Folder/Album path"
            );
            ensure!(
                rule.people <= FAMILY && rule.limit > 0 && rule.per_day > 0,
                "Invalid limits or people mask in album rule {rule_number}"
            );
            if matches!(
                rule.kind,
                Kind::Exact
                    | Kind::Include
                    | Kind::Portrait
                    | Kind::Expression
                    | Kind::Monthly
                    | Kind::Holiday
            ) {
                ensure!(
                    rule.people > 0,
                    "Missing people mask in album rule {rule_number}"
                );
            }
            ensure!(
                rule.start.as_deref().is_none_or(is_date)
                    && rule.end.as_deref().is_none_or(is_date)
                    && rule
                        .start
                        .as_ref()
                        .zip(rule.end.as_ref())
                        .is_none_or(|(start, end)| start <= end),
                "Invalid date range in album rule {rule_number}. Use valid YYYY-MM-DD dates in order."
            );
        }
        validate_templates(&self.designs, &paths)
    }
}

fn is_album_path(path: &str) -> bool {
    let Some((folder, album)) = path.split_once('/') else {
        return false;
    };
    !folder.trim().is_empty()
        && !album.trim().is_empty()
        && !album.contains('/')
        && !path.chars().any(char::is_control)
}

pub fn is_date(day: &str) -> bool {
    let [y1, y2, y3, y4, b'-', m1, m2, b'-', d1, d2] = day.as_bytes() else {
        return false;
    };
    let digits = |part: &[u8]| {
        part.iter().try_fold(0u16, |value, &byte| {
            byte.is_ascii_digit()
                .then(|| value * 10 + u16::from(byte - b'0'))
        })
    };
    let Some(year) = digits(&[*y1, *y2, *y3, *y4]).filter(|&year| year > 0) else {
        return false;
    };
    let month_days = match digits(&[*m1, *m2]) {
        Some(1 | 3 | 5 | 7 | 8 | 10 | 12) => 31,
        Some(4 | 6 | 9 | 11) => 30,
        Some(2) if year % 400 == 0 || (year % 4 == 0 && year % 100 != 0) => 29,
        Some(2) => 28,
        _ => return false,
    };
    digits(&[*d1, *d2]).is_some_and(|date| (1..=month_days).contains(&date))
}

pub fn is_date_prefix(prefix: &str) -> bool {
    if prefix.len() == 10 {
        return is_date(prefix);
    }
    prefix.len() < 10
        && prefix.bytes().enumerate().all(|(index, byte)| {
            if matches!(index, 4 | 7) {
                byte == b'-'
            } else {
                byte.is_ascii_digit()
            }
        })
        && (prefix.len() < 7 || is_date(&format!("{}-01", &prefix[..7])))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn invalid_profile_rejected() {
        let mut profile: Profile =
            serde_json::from_str(include_str!("../examples/profile.json")).unwrap();
        profile.validate().unwrap();
        let original = profile.rules[0].path.clone();
        profile.rules[0].path = profile.rules[1].path.clone();
        assert!(profile.validate().is_err());
        profile.rules[0].path = "folder/a/b".into();
        assert!(profile.validate().is_err());
        profile.rules[0].path = original;
        profile.rules[0].start = Some("2012-01-03".into());
        profile.rules[0].end = Some("2012-01-02".into());
        assert!(profile.validate().is_err());
    }

    #[test]
    fn valid_dates_are_fixed_width_gregorian_dates() {
        for date in ["2024-02-29", "2000-02-29", "0001-01-01"] {
            assert!(is_date(date));
        }
        for date in [
            "1900-02-29",
            "2025-02-29",
            "2025-04-31",
            "2025-01-00",
            "2025-1-01",
            "2025-13-01",
            "2025-00-01",
            "0000-01-01",
            "2025-é-01",
            "bad date!",
        ] {
            assert!(!is_date(date), "{date}");
        }
        assert!(is_date_prefix("2024"));
        assert!(is_date_prefix("2024-02"));
        assert!(!is_date_prefix("2024-13"));
        assert!(!is_date_prefix("2024-02-30"));
    }
}
