use crate::design::Template;
use anyhow::{Result, ensure};
use serde::Deserialize;
use std::collections::BTreeSet;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Profile {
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
impl Profile {
    pub fn validate(&self) -> Result<()> {
        ensure!(
            self.milestone.len() == 10
                && self.through.len() == 10
                && self.through >= self.milestone,
            "Invalid milestone window"
        );
        let mut paths = BTreeSet::new();
        for r in &self.rules {
            ensure!(
                r.path.split('/').count() == 2
                    && r.path.split('/').all(|s| !s.trim().is_empty())
                    && paths.insert(&r.path),
                "Expected a unique Folder/Album"
            );
            ensure!(
                r.people < 8 && r.limit > 0 && r.per_day > 0,
                "Invalid limits or people mask"
            );
            if matches!(
                r.kind,
                Kind::Exact
                    | Kind::Include
                    | Kind::Portrait
                    | Kind::Expression
                    | Kind::Monthly
                    | Kind::Holiday
            ) {
                ensure!(r.people > 0, "Missing people mask");
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn invalid_profile_rejected() {
        let mut p: Profile = serde_json::from_str(include_str!("../example.json")).unwrap();
        p.validate().unwrap();
        p.rules[0].path = p.rules[1].path.clone();
        assert!(p.validate().is_err());
        p.rules[0].path = "folder/a/b".into();
        assert!(p.validate().is_err());
    }
}
