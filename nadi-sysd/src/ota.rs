//! Declarative OTA update checks and managed `/etc/nadi/flake.nix` rendering.

use std::{
    fs,
    path::{Path, PathBuf},
    time::{SystemTime, UNIX_EPOCH},
};

use serde::Serialize;
use serde_json::Value;
use tokio::process::Command;

pub const DEFAULT_OTA_REPO: &str = "NadiOS2027/NadiOS";
pub const DEFAULT_GITHUB_API_BASE: &str = "https://api.github.com";
pub const OTA_MANAGED_MARKER: &str = "# nadi-ota-managed: true";

#[derive(Debug, Clone, Serialize)]
pub struct OtaCheckResult {
    pub channel: String,
    pub repo: String,
    pub current_version: String,
    pub current_rev: Option<String>,
    pub latest_version: String,
    pub latest_rev: Option<String>,
    pub target_ref: String,
    pub update_available: bool,
    pub flake_managed: bool,
    pub release_url: Option<String>,
    pub release_notes: Option<String>,
    pub checked_at_epoch: u64,
    pub error: Option<String>,
}

/// Split a flake reference such as `/etc/nadi#nadi` into `("/etc/nadi", "nadi")`.
pub fn flake_dir_and_attr(flake_ref: &str) -> (PathBuf, String) {
    let trimmed = flake_ref.trim();
    if let Some((dir, attr)) = trimmed.split_once('#') {
        let clean_dir = if dir.is_empty() { "/etc/nadi" } else { dir };
        let clean_attr = if attr.trim().is_empty() {
            "nadi"
        } else {
            attr.trim()
        };
        (PathBuf::from(clean_dir), clean_attr.to_string())
    } else if trimmed.is_empty() {
        (PathBuf::from("/etc/nadi"), "nadi".to_string())
    } else {
        (PathBuf::from(trimmed), "nadi".to_string())
    }
}

/// Return true only when `<flake_dir>/flake.nix` carries the explicit managed marker.
pub fn is_flake_ota_managed(flake_nix: &Path) -> bool {
    fs::read_to_string(flake_nix)
        .map(|content| content.lines().any(|line| line.trim() == OTA_MANAGED_MARKER))
        .unwrap_or(false)
}

/// Read installed OS version (`BUILD_ID`/`VERSION_ID`) and current `nadi` locked revision.
pub fn read_current_version_and_rev(flake_dir: &Path) -> (String, Option<String>) {
    let os_ver = read_os_release_version(Path::new("/etc/os-release"));
    let lock_rev = read_flake_lock_nadi_rev(&flake_dir.join("flake.lock"));
    (os_ver, lock_rev)
}

fn read_os_release_version(path: &Path) -> String {
    let Ok(raw) = fs::read_to_string(path) else {
        return "unknown".to_string();
    };
    let mut build_id = None;
    let mut version_id = None;
    for line in raw.lines() {
        let trimmed = line.trim();
        if let Some(val) = trimmed.strip_prefix("BUILD_ID=") {
            build_id = Some(val.trim_matches('"').to_string());
        } else if let Some(val) = trimmed.strip_prefix("VERSION_ID=") {
            version_id = Some(val.trim_matches('"').to_string());
        }
    }
    build_id
        .filter(|s| !s.is_empty())
        .or_else(|| version_id.filter(|s| !s.is_empty()))
        .unwrap_or_else(|| "unknown".to_string())
}

fn read_flake_lock_nadi_rev(lock_path: &Path) -> Option<String> {
    let raw = fs::read_to_string(lock_path).ok()?;
    let json: Value = serde_json::from_str(&raw).ok()?;
    let locked = json.get("nodes")?.get("nadi")?.get("locked")?;
    if let Some(rev) = locked.get("rev").and_then(|v| v.as_str())
        && !rev.is_empty()
    {
        return Some(rev.to_string());
    }
    if let Some(nar_hash) = locked.get("narHash").and_then(|v| v.as_str())
        && !nar_hash.is_empty()
    {
        return Some(format!("local:{}", &nar_hash[..nar_hash.len().min(19)]));
    }
    None
}

/// Render `/etc/nadi/flake.nix` for OTA-managed installations while keeping user hardware/custom files intact.
pub fn render_managed_flake_nix(channel: &str, repo: &str, target_ref: &str, host_attr: &str) -> String {
    let safe_attr = if host_attr
        .bytes()
        .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
        && !host_attr.is_empty()
    {
        host_attr
    } else {
        "nadi"
    };

    if channel == "local" {
        return format!(
            r#"{OTA_MANAGED_MARKER}
{{
  description = "Nadi OS — Declarative Installed System Configuration";

  inputs = {{
    nixpkgs.url = "path:/var/lib/nadi/sources/nixpkgs";
    m3shapes = {{
      url = "path:/var/lib/nadi/sources/m3shapes";
      inputs.nixpkgs.follows = "nixpkgs";
    }};
    veyra = {{
      url = "path:/var/lib/nadi/sources/veyra";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.m3shapes.follows = "m3shapes";
    }};
    nadi = {{
      url = "path:/var/lib/nadi/sources/nadi";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.veyra.follows = "veyra";
    }};
  }};

  outputs = {{ nixpkgs, nadi, ... }}: {{
    nixosConfigurations.{safe_attr} = nixpkgs.lib.nixosSystem {{
      system = "x86_64-linux";
      modules = [
        nadi.nixosModules.nadi-os
        ./hardware-configuration.nix
        ./filesystems.nix
        ./installed-base.nix
        ./custom.nix
        {{
          nadi.managedStateFile = ./state.json;
        }}
      ];
    }};
  }};
}}
"#
        );
    }

    let clean_ref = if target_ref.trim().is_empty() {
        "main"
    } else {
        target_ref.trim()
    };
    format!(
        r#"{OTA_MANAGED_MARKER}
{{
  description = "Nadi OS — Declarative Installed System Configuration (OTA)";

  nixConfig = {{
    extra-substituters = [ "https://nadios.cachix.org" ];
    extra-trusted-public-keys = [ "nadios.cachix.org-1:eCTV3wz0gKzJ8rsEp0Hd6UvzoBgi05co8cG5Hq0xB8o=" ];
  }};

  inputs = {{
    nadi.url = "github:{repo}/{clean_ref}";
    nixpkgs.follows = "nadi/nixpkgs";
  }};

  outputs = {{ nixpkgs, nadi, ... }}: {{
    nixosConfigurations.{safe_attr} = nixpkgs.lib.nixosSystem {{
      system = "x86_64-linux";
      modules = [
        nadi.nixosModules.nadi-os
        ./hardware-configuration.nix
        ./filesystems.nix
        ./installed-base.nix
        ./custom.nix
        {{
          nadi.managedStateFile = ./state.json;
        }}
      ];
    }};
  }};
}}
"#
    )
}

async fn fetch_json_url(url: &str) -> Result<Value, String> {
    let output = Command::new("curl")
        .args([
            "-fsSL",
            "--connect-timeout",
            "8",
            "--max-time",
            "15",
            "-H",
            "Accept: application/vnd.github+json",
            "-H",
            "User-Agent: nadi-sysd-ota/0.1",
            url,
        ])
        .output()
        .await
        .map_err(|err| format!("failed spawning curl: {err}"))?;

    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr).trim().to_string();
        return Err(if stderr.is_empty() {
            format!("HTTP request to {url} failed with status {}", output.status)
        } else {
            stderr
        });
    }

    serde_json::from_slice(&output.stdout)
        .map_err(|err| format!("invalid JSON response from {url}: {err}"))
}

/// Query upstream GitHub releases/commits for available Nadi OS updates.
pub async fn check_updates(
    flake_ref: &str,
    repo: &str,
    channel: &str,
    api_base: &str,
) -> OtaCheckResult {
    let (flake_dir, _) = flake_dir_and_attr(flake_ref);
    let (current_version, current_rev) = read_current_version_and_rev(&flake_dir);
    let flake_managed = is_flake_ota_managed(&flake_dir.join("flake.nix"));
    let checked_at_epoch = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);

    if channel == "local" {
        return OtaCheckResult {
            channel: channel.to_string(),
            repo: repo.to_string(),
            current_version: current_version.clone(),
            current_rev,
            latest_version: current_version,
            latest_rev: None,
            target_ref: "local".to_string(),
            update_available: false,
            flake_managed,
            release_url: None,
            release_notes: None,
            checked_at_epoch,
            error: None,
        };
    }

    let base = api_base.trim_end_matches('/');
    if channel == "stable" {
        let rel_url = format!("{base}/repos/{repo}/releases/latest");
        if let Ok(rel_json) = fetch_json_url(&rel_url).await {
            let tag = rel_json
                .get("tag_name")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .trim()
                .to_string();
            let html_url = rel_json
                .get("html_url")
                .and_then(|v| v.as_str())
                .map(|s| s.to_string());
            let notes = rel_json
                .get("body")
                .and_then(|v| v.as_str())
                .map(|s| s.chars().take(600).collect());

            if !tag.is_empty() {
                let commit_url = format!("{base}/repos/{repo}/commits/{tag}");
                let latest_rev = fetch_json_url(&commit_url)
                    .await
                    .ok()
                    .and_then(|j| j.get("sha").and_then(|v| v.as_str()).map(|s| s.to_string()));
                let update_available = match (&current_rev, &latest_rev) {
                    (Some(cur), Some(lat)) => cur != lat,
                    (None, _) => true,
                    (Some(cur), None) => !cur.starts_with(&tag),
                };
                return OtaCheckResult {
                    channel: channel.to_string(),
                    repo: repo.to_string(),
                    current_version,
                    current_rev,
                    latest_version: tag.clone(),
                    latest_rev,
                    target_ref: tag,
                    update_available,
                    flake_managed,
                    release_url: html_url,
                    release_notes: notes,
                    checked_at_epoch,
                    error: None,
                };
            }
        }
        // No published GitHub Release yet (or prerelease-only): fall back to `main`.
    }

    let main_url = format!("{base}/repos/{repo}/commits/main");
    match fetch_json_url(&main_url).await {
        Ok(commit_json) => {
            let sha = commit_json
                .get("sha")
                .and_then(|v| v.as_str())
                .map(|s| s.to_string());
            let short_ver = sha
                .as_deref()
                .map(|s| format!("main-{}", &s[..s.len().min(7)]))
                .unwrap_or_else(|| "main".to_string());
            let html_url = commit_json
                .get("html_url")
                .and_then(|v| v.as_str())
                .map(|s| s.to_string());
            let msg = commit_json
                .get("commit")
                .and_then(|c| c.get("message"))
                .and_then(|v| v.as_str())
                .and_then(|s| s.lines().next())
                .map(|s| s.to_string());
            let update_available = match (&current_rev, &sha) {
                (Some(cur), Some(lat)) => cur != lat,
                (_, Some(_)) => true,
                _ => false,
            };
            OtaCheckResult {
                channel: channel.to_string(),
                repo: repo.to_string(),
                current_version,
                current_rev,
                latest_version: short_ver,
                latest_rev: sha,
                target_ref: "main".to_string(),
                update_available,
                flake_managed,
                release_url: html_url,
                release_notes: msg,
                checked_at_epoch,
                error: None,
            }
        }
        Err(err) => OtaCheckResult {
            channel: channel.to_string(),
            repo: repo.to_string(),
            current_version,
            current_rev,
            latest_version: String::new(),
            latest_rev: None,
            target_ref: "main".to_string(),
            update_available: false,
            flake_managed,
            release_url: None,
            release_notes: None,
            checked_at_epoch,
            error: Some(err),
        },
    }
}
