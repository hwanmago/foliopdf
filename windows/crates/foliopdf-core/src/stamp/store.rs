use std::path::{Path, PathBuf};

use base64::engine::general_purpose::STANDARD as BASE64;
use base64::Engine;
use chrono::Utc;
use serde::{de::DeserializeOwned, Serialize};
use uuid::Uuid;

use crate::error::{FolioError, Result};
use crate::models::{SavedSignature, SavedStamp};

pub struct StampStore {
    dir: PathBuf,
}

impl StampStore {
    pub fn new(base_data_dir: &Path) -> Self {
        Self {
            dir: base_data_dir.join("stamps"),
        }
    }

    pub fn list(&self) -> Result<Vec<SavedStamp>> {
        let mut items: Vec<SavedStamp> = read_index(&self.dir)?;
        for item in &mut items {
            if let Ok(bytes) = std::fs::read(self.dir.join(&item.file_name)) {
                item.png_base64 = Some(BASE64.encode(bytes));
            }
        }
        Ok(items)
    }

    pub fn save(&self, name: &str, png_bytes: &[u8]) -> Result<SavedStamp> {
        std::fs::create_dir_all(&self.dir)?;
        let id = Uuid::new_v4().to_string();
        let file_name = format!("{id}.png");
        std::fs::write(self.dir.join(&file_name), png_bytes)?;

        let clean_name = name.trim();
        let item = SavedStamp {
            id,
            name: if clean_name.is_empty() {
                "Stamp".to_string()
            } else {
                clean_name.to_string()
            },
            file_name,
            created_at: Utc::now().to_rfc3339(),
            png_base64: Some(BASE64.encode(png_bytes)),
        };

        let mut items: Vec<SavedStamp> = read_index(&self.dir)?;
        let mut stored = item.clone();
        stored.png_base64 = None;
        items.insert(0, stored);
        write_index(&self.dir, &items)?;
        Ok(item)
    }

    pub fn rename(&self, id: &str, new_name: &str) -> Result<()> {
        let trimmed = new_name.trim();
        if trimmed.is_empty() {
            return Err(FolioError::Storage("Name cannot be empty.".to_string()));
        }
        let mut items: Vec<SavedStamp> = read_index(&self.dir)?;
        if let Some(item) = items.iter_mut().find(|i| i.id == id) {
            item.name = trimmed.to_string();
            write_index(&self.dir, &items)?;
        }
        Ok(())
    }

    pub fn delete(&self, id: &str) -> Result<()> {
        let mut items: Vec<SavedStamp> = read_index(&self.dir)?;
        if let Some(pos) = items.iter().position(|i| i.id == id) {
            let removed = items.remove(pos);
            let _ = std::fs::remove_file(self.dir.join(&removed.file_name));
            write_index(&self.dir, &items)?;
        }
        Ok(())
    }
}

pub struct SignatureStore {
    dir: PathBuf,
}

impl SignatureStore {
    pub fn new(base_data_dir: &Path) -> Self {
        Self {
            dir: base_data_dir.join("signatures"),
        }
    }

    pub fn list(&self) -> Result<Vec<SavedSignature>> {
        let mut items: Vec<SavedSignature> = read_index(&self.dir)?;
        for item in &mut items {
            if let Ok(bytes) = std::fs::read(self.dir.join(&item.file_name)) {
                item.png_base64 = Some(BASE64.encode(bytes));
            }
        }
        Ok(items)
    }

    pub fn save(&self, name: &str, png_bytes: &[u8]) -> Result<SavedSignature> {
        std::fs::create_dir_all(&self.dir)?;
        let id = Uuid::new_v4().to_string();
        let file_name = format!("{id}.png");
        std::fs::write(self.dir.join(&file_name), png_bytes)?;

        let clean_name = name.trim();
        let item = SavedSignature {
            id,
            name: if clean_name.is_empty() {
                "Signature".to_string()
            } else {
                clean_name.to_string()
            },
            file_name,
            created_at: Utc::now().to_rfc3339(),
            png_base64: Some(BASE64.encode(png_bytes)),
        };

        let mut items: Vec<SavedSignature> = read_index(&self.dir)?;
        let mut stored = item.clone();
        stored.png_base64 = None;
        items.insert(0, stored);
        write_index(&self.dir, &items)?;
        Ok(item)
    }

    pub fn delete(&self, id: &str) -> Result<()> {
        let mut items: Vec<SavedSignature> = read_index(&self.dir)?;
        if let Some(pos) = items.iter().position(|i| i.id == id) {
            let removed = items.remove(pos);
            let _ = std::fs::remove_file(self.dir.join(&removed.file_name));
            write_index(&self.dir, &items)?;
        }
        Ok(())
    }
}

fn read_index<T: DeserializeOwned>(dir: &Path) -> Result<Vec<T>> {
    let idx = dir.join("index.json");
    if !idx.is_file() {
        return Ok(Vec::new());
    }
    let raw = std::fs::read_to_string(idx)?;
    Ok(serde_json::from_str(&raw).unwrap_or_default())
}

fn write_index<T: Serialize>(dir: &Path, items: &[T]) -> Result<()> {
    std::fs::create_dir_all(dir)?;
    let idx = dir.join("index.json");
    let tmp = dir.join(".index.json.tmp");
    let json = serde_json::to_string_pretty(items)?;
    std::fs::write(&tmp, json)?;
    std::fs::rename(tmp, idx)?;
    Ok(())
}
