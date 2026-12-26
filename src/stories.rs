//! Propose bounded collections from completed capture months. All date strings
//! use the camera's local day. Coarse locations never leave the engine.
use crate::{
    photo::{CHILD, Photo},
    profile::{Kind, Profile, is_date},
    select::{Groups, pick},
};
use serde::Serialize;
use std::collections::{BTreeMap, BTreeSet};

#[derive(Serialize)]
pub struct Story<'a> {
    kind: &'static str,
    day: &'a str,
    folder: String,
    age: i32,
    smiling: bool,
    together: bool,
    ids: Vec<&'a str>,
}

type Area = (i32, i32);

fn distance(a: Area, b: Area) -> f64 {
    let north = f64::from(a.0 - b.0);
    let east = f64::from((a.1 - b.1).abs());
    let scale = (f64::from(a.0 + b.0) / 40.).to_radians().cos();
    north.hypot(east.min(7200. - east) * scale) * 5.56
}

// Distinct days make a single prolific outing a poor home candidate.
fn frequent_area(photos: &[Photo]) -> Option<Area> {
    let mut days = BTreeMap::<Area, BTreeSet<&str>>::new();
    for p in photos.iter().filter(|p| p.safe() && p.people != 0) {
        if let Some(area) = p.location {
            days.entry(area).or_default().insert(&p.day);
        }
    }
    days.into_iter()
        .filter(|(_, days)| days.len() >= 10)
        .max_by_key(|(_, days)| days.len())
        .map(|(area, _)| area)
}

fn month_index(day: &str) -> i32 {
    // All callers use validated ISO dates.
    day[..4].parse::<i32>().unwrap() * 12 + day[5..7].parse::<i32>().unwrap()
}

fn folder(profile: &Profile, kind: &str) -> String {
    let (matches, default): (fn(&Kind) -> bool, _) = match kind {
        "trip" => (|k| matches!(k, Kind::Location), "Travels"),
        "year" => (|k| matches!(k, Kind::Highlights), "Through the Years"),
        "milestone" => (|k| matches!(k, Kind::Monthly), "Milestones"),
        "holiday" => (|k| matches!(k, Kind::Holiday), "Holidays"),
        _ => return "Family Stories".into(),
    };
    let roots: BTreeSet<_> = profile
        .rules
        .iter()
        .filter(|r| matches(&r.kind))
        .filter_map(|r| r.path.split_once('/').map(|pair| pair.0))
        .collect();
    if roots.len() == 1 {
        roots.first().unwrap().to_string()
    } else {
        default.into()
    }
}

pub fn discover<'a>(
    photos: &'a [Photo],
    profile: &Profile,
    albums: &Groups<'a>,
    from: &str,
    until: &str,
) -> Vec<Story<'a>> {
    let mut stories = Vec::new();
    if !profile.automatic_stories || !is_date(from) || !is_date(until) || from >= until {
        return stories;
    }
    let base = frequent_area(photos);
    let mut months = BTreeMap::<&str, Vec<&Photo>>::new();
    let mut years = BTreeMap::<&str, Vec<&Photo>>::new();
    for p in photos.iter().filter(|p| {
        p.safe() && (!p.v.utility || p.favorite) && p.people != 0 && p.day.as_str() < until
    }) {
        if p.day.as_str() >= from {
            months.entry(p.month()).or_default().push(p);
        }
        let year = &p.day[..4];
        if year >= &from[..4] && year < &until[..4] {
            years.entry(year).or_default().push(p);
        }
    }
    let mut existing: Vec<BTreeSet<&str>> = albums
        .values()
        .map(|list| list.iter().map(|p| p.id.as_str()).collect())
        .collect();
    let mut propose = |kind, day: &'a str, age, mut chosen: Vec<&'a Photo>| {
        if chosen.len() < 3 {
            return false;
        }
        chosen.sort_by_key(|p| p.time);
        let ids: Vec<_> = chosen.iter().map(|p| p.id.as_str()).collect();
        // Compare sets of similar size so a broad family album doesn't suppress a birthday.
        if existing.iter().any(|other| {
            ids.iter().filter(|id| other.contains(**id)).count() * 5
                >= ids.len().max(other.len()) * 4
        }) {
            return false;
        }
        existing.push(ids.iter().copied().collect());
        stories.push(Story {
            kind,
            day,
            folder: folder(profile, kind),
            age,
            ids,
            smiling: chosen.iter().filter(|p| p.smile).count() >= 2,
            together: chosen.iter().any(|p| p.people.count_ones() >= 2),
        });
        true
    };
    for (month, family) in months {
        let age = month_index(&family[0].day) - month_index(&profile.milestone);
        let mut reserved = BTreeSet::new();
        if matches!(age, 1 | 3 | 6 | 9) || (age > 0 && age % 12 == 0) {
            let target = profile.milestone[8..].parse::<i32>().unwrap();
            let target = (28..=target.max(28))
                .rev()
                .find(|d| is_date(&format!("{month}-{d}")))
                .unwrap()
                .min(target);
            let near = family.iter().copied().filter(|p| {
                p.has(CHILD) && (p.day[8..].parse::<i32>().unwrap() - target).abs() <= 3
            });
            let chosen = pick(near, 12, 6);
            reserved.extend(chosen.iter().map(|p| p.day.as_str()));
            propose("milestone", month, age, chosen);
        }
        if month.ends_with("-12") {
            let holiday = family
                .iter()
                .copied()
                .filter(|p| p.day.ends_with("-12-24") || p.day.ends_with("-12-25"));
            let chosen = pick(holiday, 16, 10);
            reserved.extend(chosen.iter().map(|p| p.day.as_str()));
            let covered = profile.rules.iter().any(|r| {
                matches!(r.kind, Kind::Holiday)
                    && albums.contains_key(&r.path)
                    && chosen.iter().any(|p| {
                        r.start.as_ref().is_none_or(|s| s <= &p.day)
                            && r.end.as_ref().is_none_or(|e| e >= &p.day)
                    })
            });
            if !covered {
                propose("holiday", month, age, chosen);
            }
        }
        let available: Vec<_> = family
            .into_iter()
            .filter(|p| !reserved.contains(p.day.as_str()))
            .collect();
        // One coherent trip per month. Require several distinct photographs
        // well away from a repeatedly observed area, never guess a city.
        if let Some(home) = base {
            let away: Vec<_> = available
                .iter()
                .copied()
                .filter(|p| p.location.is_some_and(|l| distance(home, l) > 80.))
                .collect();
            let mut visits: Vec<Vec<&Photo>> = vec![];
            for p in away {
                if let Some(v) = visits.last_mut()
                    && p.time.abs_diff(v.last().unwrap().time) <= 48 * 3600
                    && distance(v[0].location.unwrap(), p.location.unwrap()) <= 60.
                {
                    v.push(p);
                } else {
                    visits.push(vec![p]);
                }
            }
            if let Some(visit) = visits.into_iter().max_by_key(Vec::len) {
                let mut chosen = pick(visit, 18, 8);
                chosen.sort_by_key(|p| p.time);
                if chosen.len() >= 5
                    && chosen
                        .first()
                        .unwrap()
                        .time
                        .abs_diff(chosen.last().unwrap().time)
                        >= 1200
                {
                    reserved.extend(chosen.iter().map(|p| p.day.as_str()));
                    propose("trip", &chosen[0].day, 0, chosen);
                }
            }
        }
        let mut days = BTreeMap::<&str, Vec<&Photo>>::new();
        for p in available
            .into_iter()
            .filter(|p| !reserved.contains(p.day.as_str()))
        {
            days.entry(&p.day).or_default().push(p);
        }
        let best = days
            .into_iter()
            .filter(|(_, v)| v.len() >= 6)
            .map(|(day, v)| (day, pick(v, 10, 10)))
            .filter(|(_, v)| {
                v.len() >= 5
                    && v.iter().any(|p| p.favorite || p.people.count_ones() >= 2)
                    && v.iter()
                        .map(|p| p.time)
                        .max()
                        .unwrap()
                        .abs_diff(v.iter().map(|p| p.time).min().unwrap())
                        >= 1800
            })
            .max_by(|a, b| {
                let score = |v: &Vec<&Photo>| v.iter().map(|p| p.score()).sum::<f64>();
                score(&a.1).total_cmp(&score(&b.1))
            });
        if let Some((day, chosen)) = best {
            propose("day", day, 0, chosen);
        }
    }
    for (year, family) in years {
        let covered = profile.rules.iter().any(|r| {
            matches!(r.kind, Kind::Highlights)
                && albums.contains_key(&r.path)
                && r.start.as_ref().is_some_and(|d| d.starts_with(year))
                && r.end.as_ref().is_some_and(|d| d.starts_with(year))
        });
        if !covered
            && family
                .iter()
                .map(|p| p.month())
                .collect::<BTreeSet<_>>()
                .len()
                >= 3
        {
            propose("year", year, 0, pick(family, 36, 3));
        }
    }
    stories
}

#[cfg(test)]
mod tests {
    use super::*;
    fn profile() -> Profile {
        serde_json::from_str(r#"{"milestone":"2019-08-31","through":"2019-09-30","reference_album":"Family","rules":[]}"#).unwrap()
    }
    fn series(day: &str, count: usize) -> Vec<Photo> {
        (0..count)
            .map(|i| Photo {
                id: format!("{day}-{i}"),
                day: day.into(),
                time: i as i64 * 900,
                people: 5,
                smile: i % 2 == 0,
                ..Default::default()
            })
            .collect()
    }
    #[test]
    fn milestone_uses_leap_day_and_confirmed_people() {
        let mut photos = series("2020-02-29", 5);
        photos[0].people = 1;
        photos[1].conflict = true;
        let found = discover(
            &photos,
            &profile(),
            &Groups::new(),
            "2020-02-01",
            "2020-03-01",
        );
        assert_eq!(found.len(), 1);
        assert_eq!(
            (found[0].kind, found[0].age, found[0].ids.len()),
            ("milestone", 6, 3)
        );
        if let Ok(path) = std::env::var("KEEPSAKE_TEST_FIXTURE") {
            std::fs::write(
                format!("{path}.stories"),
                serde_json::to_vec(&found).unwrap(),
            )
            .unwrap();
        }
    }
    #[test]
    fn bounded_windows_and_duplicates() {
        let photos = series("2021-01-10", 8);
        let mut config = profile();
        let scan =
            |p: &Profile, g: &Groups| discover(&photos, p, g, "2021-01-01", "2021-02-01").len();
        assert_eq!(scan(&config, &Groups::new()), 1);
        assert!(discover(&photos, &config, &Groups::new(), "2020-12-01", "2021-01-01").is_empty());
        let existing = Groups::from([("Family/One day".into(), photos.iter().collect())]);
        assert_eq!(scan(&config, &existing), 0);
        config.automatic_stories = false;
        assert_eq!(scan(&config, &Groups::new()), 0);
    }
    #[test]
    fn bursts_and_documents_are_not_events() {
        let mut photos = series("2021-01-10", 10);
        for p in &mut photos {
            p.burst = "burst".into()
        }
        photos[0].screen = true;
        photos[1].v.document = true;
        assert!(
            discover(
                &photos,
                &profile(),
                &Groups::new(),
                "2021-01-01",
                "2021-02-01"
            )
            .is_empty()
        );
    }
    #[test]
    fn trips_require_an_established_base_and_a_coherent_visit() {
        let mut home = series("2020-12-01", 10);
        for (i, p) in home.iter_mut().enumerate() {
            p.day = format!("2020-12-{:02}", i + 1);
            p.location = Some((0, 0));
        }
        let mut trip = series("2021-01-17", 8);
        for p in &mut trip {
            p.location = Some((200, 200));
        }
        let kinds = |photos: &[Photo]| {
            discover(
                photos,
                &profile(),
                &Groups::new(),
                "2021-01-01",
                "2021-02-01",
            )
            .into_iter()
            .map(|s| s.kind)
            .collect::<Vec<_>>()
        };
        assert_eq!(kinds(&trip), ["day"]);
        home.extend(trip);
        assert_eq!(kinds(&home), ["trip"]);
    }
    #[test]
    fn closed_year_includes_earlier_months_and_one_holiday() {
        let mut photos = series("2021-01-01", 2);
        photos.extend(series("2021-05-04", 2));
        photos.extend(series("2021-12-25", 6));
        let found = discover(
            &photos,
            &profile(),
            &Groups::new(),
            "2021-12-01",
            "2022-01-01",
        );
        assert_eq!(
            found.into_iter().map(|s| s.kind).collect::<Vec<_>>(),
            ["holiday", "year"]
        );
    }
}
