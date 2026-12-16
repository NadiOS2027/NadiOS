//! NixOS system profile generation discovery (`/nix/var/nix/profiles`).

use std::{
    fs,
    path::{Path, PathBuf},
    time::UNIX_EPOCH,
};

use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct GenerationInfo {
    pub id: u64,
    pub active: bool,
    pub nixos_version: String,
    pub created_at: u64,
    pub profile_path: String,
}

pub fn list_system_generations(profiles_dir: &Path) -> Vec<GenerationInfo> {
    let active_id = detect_active_generation_id(&profiles_dir.join("system"));
    let Ok(entries) = fs::read_dir(profiles_dir) else {
        return Vec::new();
    };

    let mut out = Vec::new();
    for entry in entries.flatten() {
        let name_os = entry.file_name();
        let Some(name) = name_os.to_str() else {
            continue;
        };
        let Some(num_part) = name
            .strip_prefix("system-")
            .and_then(|rest| rest.strip_suffix("-link"))
        else {
            continue;
        };
        let Ok(id) = num_part.parse::<u64>() else {
            continue;
        };
        let link_path = entry.path();
        let created_at = fs::symlink_metadata(&link_path)
            .ok()
            .and_then(|m| m.modified().ok())
            .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
            .map_or(0, |d| d.as_secs());
        let nixos_version = read_nixos_version(&link_path);
        out.push(GenerationInfo {
            id,
            active: Some(id) == active_id,
            nixos_version,
            created_at,
            profile_path: link_path.display().to_string(),
        });
    }

    out.sort_by(|a, b| b.id.cmp(&a.id));
    out
}

pub fn resolve_rollback_target(profiles_dir: &Path, requested: u64) -> Result<u64, String> {
    let gens = list_system_generations(profiles_dir);
    if gens.is_empty() {
        return Err(format!(
            "no Nadi OS system generations found under {}",
            profiles_dir.display()
        ));
    }
    let active_id = gens.iter().find(|g| g.active).map(|g| g.id);

    if requested == 0 {
        let candidate = gens
            .iter()
            .find(|g| Some(g.id) != active_id && active_id.is_none_or(|a| g.id < a))
            .or_else(|| gens.iter().find(|g| Some(g.id) != active_id));
        let Some(target) = candidate else {
            return Err("no previous system generation available to roll back to".to_string());
        };
        return Ok(target.id);
    }

    if !gens.iter().any(|g| g.id == requested) {
        return Err(format!(
            "system generation {requested} does not exist under {}",
            profiles_dir.display()
        ));
    }
    if Some(requested) == active_id {
        return Err(format!("generation {requested} is already active"));
    }
    Ok(requested)
}

fn detect_active_generation_id(system_link: &Path) -> Option<u64> {
    let target = fs::read_link(system_link).ok()?;
    extract_generation_id_from_target(&target)
}

fn extract_generation_id_from_target(target: &Path) -> Option<u64> {
    let file_name = target.file_name()?.to_str()?;
    file_name
        .strip_prefix("system-")
        .and_then(|rest| rest.strip_suffix("-link"))
        .and_then(|n| n.parse::<u64>().ok())
}

fn read_nixos_version(link_path: &Path) -> String {
    let candidate: PathBuf = link_path.join("nixos-version");
    fs::read_to_string(candidate)
        .map(|s| s.trim().to_string())
        .unwrap_or_default()
}
