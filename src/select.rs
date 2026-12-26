use crate::photo::Photo;
use std::collections::{BTreeMap, HashMap};
pub type Groups<'a> = BTreeMap<String, Vec<&'a Photo>>;

impl Photo {
    pub fn portrait(&self) -> bool {
        self.v.aspect < 0.92 && !self.v.boxes.is_empty()
    }
    pub fn score(&self) -> f64 {
        let v = &self.v;
        let placement = v
            .boxes
            .iter()
            .map(|b| {
                let x = b[0] + b[2] * 0.5;
                let y = b[1] + b[3] * 0.5;
                (1. - (x - 0.5).abs() - (y - 0.39).abs()).max(0.)
            })
            .fold(0., f64::max);
        let faces = if v.boxes.is_empty() { 0.17 } else { v.quality };
        let relationship = match self.people.count_ones() {
            3 => 0.21,
            2 => 0.11,
            1 => 0.06,
            _ => 0.,
        };
        v.beauty * 0.39
            + v.detail * 0.10
            + v.exposure * 0.13
            + faces * 0.28
            + placement * 0.09
            + relationship
            + if self.smile { 0.035 } else { 0. }
            + if self.favorite { 0.42 } else { 0. }
            + if self.edited { 0.045 } else { 0. }
            + if self.album { 0.012 } else { 0. }
            - if v.utility { 0.24 } else { 0. }
            + if self.milestone || self.day.ends_with("-12-25") {
                0.06
            } else {
                0.
            }
    }
    fn similarity(&self, other: &Self) -> f32 {
        self.feature
            .iter()
            .zip(&other.feature)
            .map(|(a, b)| a * b)
            .sum()
    }
}

// Greedy reranking with an incremental similarity penalty and calendar diversity.
pub fn pick<'a>(
    input: impl IntoIterator<Item = &'a Photo>,
    limit: usize,
    per_day: usize,
) -> Vec<&'a Photo> {
    let mut pool: Vec<_> = input
        .into_iter()
        .filter(|p| p.safe())
        .map(|p| (p, p.score(), 0.0f64))
        .collect();
    let mut out = Vec::new();
    let mut days = HashMap::new();
    let mut areas = HashMap::new();
    let mut months = HashMap::new();
    while !pool.is_empty() && out.len() < limit {
        let rank = |(p, base, penalty): &(&Photo, f64, f64)| {
            let day = *days.get(&p.day).unwrap_or(&0) as f64;
            let month = *months.get(p.month()).unwrap_or(&0) as f64;
            let place = p
                .location
                .and_then(|l| areas.get(&l).copied())
                .unwrap_or_default() as f64;
            base - penalty - 0.066 * day.sqrt() - 0.038 * month.sqrt() - 0.018 * place.sqrt()
        };
        // Keep the last maximal position, using the catalog ordering and swap removal
        // that existing plans were built with.
        let best = pool
            .iter()
            .enumerate()
            .max_by(|a, b| rank(a.1).total_cmp(&rank(b.1)))
            .unwrap()
            .0;
        let (chosen, _, _) = pool.swap_remove(best);
        out.push(chosen);
        *days.entry(&chosen.day).or_insert(0) += 1usize;
        *months.entry(chosen.month()).or_insert(0) += 1usize;
        if let Some(l) = chosen.location {
            *areas.entry(l).or_insert(0) += 1usize;
        }
        pool.retain_mut(|(p, _, penalty)| {
            if days.get(&p.day).copied().unwrap_or_default() >= per_day
                || (!p.burst.is_empty() && p.burst == chosen.burst)
            {
                return false;
            }
            let gap = chosen.time.abs_diff(p.time);
            let sim = p.similarity(chosen);
            if sim > 0.966 || (gap <= 120 && sim > 0.86) || (gap <= 8 && sim > 0.68) {
                return false;
            }
            *penalty = penalty
                .max(f64::from((sim - 0.56).max(0.)) * 0.56 + if gap < 120 { 0.14 } else { 0. });
            true
        });
    }
    out
}

pub fn albums<'a>(photos: &'a [Photo], profile: &crate::profile::Profile) -> Groups<'a> {
    use crate::profile::Kind::*;
    let mut groups = Groups::new();
    for r in &profile.rules {
        let pool = photos.iter().filter(|p| {
            if r.start.as_ref().is_some_and(|s| &p.day < s)
                || r.end.as_ref().is_some_and(|s| &p.day > s)
            {
                return false;
            }
            match r.kind {
                Family => p.people != 0,
                Include | Monthly => p.has(r.people),
                Exact => p.people == r.people,
                Portrait => p.people == r.people && p.portrait() && p.v.boxes.len() == 1,
                Expression => {
                    p.people == r.people
                        && p.v.boxes.len() == 1
                        && (p.smile || p.v.boxes[0][2] > 0.31)
                }
                Holiday => {
                    p.has(r.people)
                        && (p.v.festive || p.day.ends_with("-12-24") || p.day.ends_with("-12-25"))
                }
                Highlights => !p.v.utility || p.favorite,
                Location => p.location.is_some() && !p.v.utility,
            }
        });
        let mut out = if matches!(r.kind, Monthly) {
            let mut by_month: BTreeMap<&str, Vec<&Photo>> = BTreeMap::new();
            for p in pool {
                by_month.entry(p.month()).or_default().push(p);
            }
            by_month
                .into_values()
                .flat_map(|v| pick(v, r.limit, r.per_day))
                .collect()
        } else {
            pick(pool, r.limit, r.per_day)
        };
        out.sort_by_key(|p| p.time);
        if out.len() >= 3 {
            groups.insert(r.path.clone(), out);
        }
    }
    groups
}
#[cfg(test)]
mod tests {
    use super::*;
    fn image(id: &str, t: i64, v: Vec<f32>) -> Photo {
        Photo {
            id: id.into(),
            day: "2010-01-03".into(),
            time: t,
            feature: v,
            ..Default::default()
        }
    }
    #[test]
    fn favorites_and_similarity() {
        let a = image("a", 10, vec![1., 0.]);
        let mut b = image("b", 11, vec![1., 0.]);
        b.favorite = true;
        let c = image("c", 12, vec![0., 1.]);
        let picked = pick([&a, &b, &c], 3, 3);
        assert_eq!(
            picked.iter().map(|p| p.id.as_str()).collect::<Vec<_>>(),
            ["b", "c"]
        );
    }
    #[test]
    fn ties_keep_catalog_pick_order_across_extreme_timestamps() {
        let first = image("first", i64::MIN, vec![1., 0., 0.]);
        let second = image("second", 0, vec![0., 1., 0.]);
        let third = image("third", i64::MAX, vec![0., 0., 1.]);
        let picked = pick([&first, &second, &third], 3, 3);
        assert_eq!(
            picked
                .iter()
                .map(|photo| photo.id.as_str())
                .collect::<Vec<_>>(),
            ["third", "second", "first"]
        );
    }

    #[test]
    fn safeguards() {
        let mut p = image("p", 0, vec![]);
        p.people = 4;
        p.conflict = true;
        assert!(!p.safe());
        p.conflict = false;
        assert!(p.safe());
        p.screen = true;
        assert!(!p.safe());
    }
}
