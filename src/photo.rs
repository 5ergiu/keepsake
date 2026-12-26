use serde::Deserialize;

pub const CHILD: u8 = 0b100;
pub const FAMILY: u8 = 0b111;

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
    pub vector: String,
}

impl Photo {
    pub fn has(&self, mask: u8) -> bool {
        self.people & mask == mask
    }

    pub fn safe(&self) -> bool {
        !self.screen && !self.v.document && !self.conflict
    }

    pub fn month(&self) -> &str {
        self.day.get(..7).unwrap_or_default()
    }
}

pub fn is_asset_id(id: &str) -> bool {
    id.len() == 36
        && id.bytes().enumerate().all(|(index, byte)| {
            if matches!(index, 8 | 13 | 18 | 23) {
                byte == b'-'
            } else {
                byte.is_ascii_hexdigit()
            }
        })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn asset_ids_use_uuid_layout() {
        assert!(is_asset_id("550e8400-E29B-41d4-A716-446655440000"));
        assert!(!is_asset_id("------------------------------------"));
        assert!(!is_asset_id("-50e84000E29B-41d4-A716-446655440000"));
        assert!(!is_asset_id("550e8400-E29B-41d4-A716-44665544000/"));
    }
}
