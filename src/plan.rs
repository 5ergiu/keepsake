use crate::{
    design::{self, Design},
    photo::{CHILD, Photo},
    profile::Profile,
    select,
};
use anyhow::{Context, Result};
use serde::Serialize;
use std::{collections::HashSet, path::Path};

#[derive(Serialize)]
struct Album<'a> {
    path: String,
    ids: Vec<&'a str>,
}

#[derive(Serialize)]
pub struct Plan<'a> {
    photos: usize,
    unique: usize,
    albums: Vec<Album<'a>>,
    designs: Vec<Design>,
    review: Vec<&'a str>,
}

impl<'a> Plan<'a> {
    pub fn build(photos: &'a [Photo], profile: Profile) -> Result<Self> {
        let groups = select::albums(photos, &profile);
        let designs = design::layouts(&groups, profile.designs)?;
        let albums: Vec<_> = groups
            .into_iter()
            .map(|(path, photos)| Album {
                path,
                ids: photos.into_iter().map(|photo| photo.id.as_str()).collect(),
            })
            .collect();
        let unique = albums
            .iter()
            .flat_map(|album| &album.ids)
            .collect::<HashSet<_>>()
            .len();
        let review = photos
            .iter()
            .filter(|photo| photo.day == profile.milestone && !photo.has(CHILD))
            .map(|photo| photo.id.as_str())
            .collect();
        Ok(Self {
            photos: photos.len(),
            unique,
            albums,
            designs,
            review,
        })
    }

    pub fn save(&self, state: &Path) -> Result<()> {
        let mut output =
            tempfile::NamedTempFile::new_in(state).context("Cannot create a temporary plan")?;
        // Match the existing JSON object's field ordering, including nested objects.
        serde_json::to_writer(&mut output, &serde_json::to_value(self)?)?;
        output
            .persist(state.join("plan.json"))
            .context("Cannot publish the plan")?;
        Ok(())
    }
}
