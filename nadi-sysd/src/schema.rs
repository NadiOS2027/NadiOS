//! Validated schema, patch application, and atomic persistence for `/etc/nadi/state.json`.

use std::{
    fs,
    io::Write,
    path::Path,
};

use serde::{Deserialize, Serialize};
use thiserror::Error;

pub const DEFAULT_STATE_PATH: &str = "/etc/nadi/state.json";
pub const DEFAULT_CUSTOM_NIX_PATH: &str = "/etc/nadi/custom.nix";
pub const DEFAULT_PROFILES_DIR: &str = "/nix/var/nix/profiles";

#[derive(Debug, Error)]
pub enum SchemaError {
    #[error("invalid JSON payload: {0}")]
    InvalidJson(#[from] serde_json::Error),
    #[error("unsupported schema_version {0}; expected 1")]
    UnsupportedSchemaVersion(u32),
    #[error("invalid hostName '{0}': must satisfy RFC-1123 label rules (1-63 chars [a-zA-Z0-9-])")]
    InvalidHostName(String),
    #[error("invalid locale '{0}': expected e.g. zh_CN.UTF-8 or en_US.UTF-8")]
    InvalidLocale(String),
    #[error("invalid greeterMode '{0}': expected 'session-lock' or 'greetd-handoff'")]
    InvalidGreeterMode(String),
    #[error("invalid otaChannel '{0}': expected 'stable', 'main', or 'local'")]
    InvalidOtaChannel(String),
    #[error("invalid defaultUser '{0}': expected POSIX username [a-z_][a-z0-9_-]{{0,31}}")]
    InvalidDefaultUser(String),
    #[error("invalid extraPackages entry '{0}': expected simple nixpkgs attribute name")]
    InvalidPackageName(String),
    #[error("empty patch: at least one field must be specified")]
    EmptyPatch,
    #[error("I/O error persisting state: {0}")]
    Io(#[from] std::io::Error),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum ApplyMode {
    Auto,
    Switch,
    Boot,
    Test,
    DryActivate,
}

impl ApplyMode {
    pub fn parse(raw: &str) -> Result<Self, String> {
        match raw.trim().to_ascii_lowercase().as_str() {
            "" | "auto" => Ok(Self::Auto),
            "switch" => Ok(Self::Switch),
            "boot" => Ok(Self::Boot),
            "test" => Ok(Self::Test),
            "dry-activate" => Ok(Self::DryActivate),
            other => Err(format!(
                "unsupported apply mode '{other}'; expected auto | switch | boot | test | dry-activate"
            )),
        }
    }

    pub fn resolve_nixos_subcommand(self, patch: &StatePatch) -> &'static str {
        match self {
            Self::Auto => {
                if patch.nvidia_enable.is_some() || patch.nvidia_open.is_some() {
                    "boot"
                } else {
                    "switch"
                }
            }
            Self::Switch => "switch",
            Self::Boot => "boot",
            Self::Test => "test",
            Self::DryActivate => "dry-activate",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct ManagedState {
    pub schema_version: u32,
    #[serde(rename = "hostName")]
    pub host_name: String,
    pub locale: String,
    #[serde(rename = "nvidiaEnable")]
    pub nvidia_enable: bool,
    #[serde(rename = "nvidiaOpen")]
    pub nvidia_open: bool,
    #[serde(rename = "flatpakEnable")]
    pub flatpak_enable: bool,
    #[serde(rename = "linyapsEnable")]
    pub linyaps_enable: bool,
    #[serde(rename = "xwaylandEnable")]
    pub xwayland_enable: bool,
    #[serde(rename = "greeterMode")]
    pub greeter_mode: String,
    #[serde(rename = "defaultUser", default)]
    pub default_user: Option<String>,
    #[serde(rename = "otaChannel", default = "default_ota_channel")]
    pub ota_channel: String,
    #[serde(rename = "extraPackages")]
    pub extra_packages: Vec<String>,
}

fn default_ota_channel() -> String {
    "stable".to_string()
}

impl Default for ManagedState {
    fn default() -> Self {
        Self {
            schema_version: 1,
            host_name: "nadi".to_string(),
            locale: "zh_CN.UTF-8".to_string(),
            nvidia_enable: false,
            nvidia_open: true,
            flatpak_enable: true,
            linyaps_enable: true,
            xwayland_enable: false,
            greeter_mode: "session-lock".to_string(),
            default_user: None,
            ota_channel: default_ota_channel(),
            extra_packages: Vec::new(),
        }
    }
}

impl ManagedState {
    pub fn validate(&self) -> Result<(), SchemaError> {
        if self.schema_version != 1 {
            return Err(SchemaError::UnsupportedSchemaVersion(self.schema_version));
        }
        validate_host_name(&self.host_name)?;
        validate_locale(&self.locale)?;
        validate_greeter_mode(&self.greeter_mode)?;
        validate_ota_channel(&self.ota_channel)?;
        if let Some(ref user) = self.default_user {
            if !user.is_empty() {
                validate_default_user(user)?;
            }
        }
        for pkg in &self.extra_packages {
            validate_package_name(pkg)?;
        }
        Ok(())
    }

    pub fn apply_patch(&self, patch: &StatePatch) -> Result<Self, SchemaError> {
        patch.validate()?;
        let mut next = self.clone();
        if let Some(ref v) = patch.host_name {
            next.host_name = v.clone();
        }
        if let Some(ref v) = patch.locale {
            next.locale = v.clone();
        }
        if let Some(v) = patch.nvidia_enable {
            next.nvidia_enable = v;
        }
        if let Some(v) = patch.nvidia_open {
            next.nvidia_open = v;
        }
        if let Some(v) = patch.flatpak_enable {
            next.flatpak_enable = v;
        }
        if let Some(v) = patch.linyaps_enable {
            next.linyaps_enable = v;
        }
        if let Some(v) = patch.xwayland_enable {
            next.xwayland_enable = v;
        }
        if let Some(ref v) = patch.greeter_mode {
            next.greeter_mode = v.clone();
        }
        if let Some(ref v) = patch.default_user {
            next.default_user = if v.is_empty() { None } else { Some(v.clone()) };
        }
        if let Some(ref v) = patch.ota_channel {
            next.ota_channel = v.clone();
        }
        if let Some(ref v) = patch.extra_packages {
            next.extra_packages = v.clone();
        }
        next.validate()?;
        Ok(next)
    }

    pub fn load_or_default(path: &Path) -> Result<Self, SchemaError> {
        match fs::read_to_string(path) {
            Ok(raw) => {
                let parsed: Self = serde_json::from_str(&raw)?;
                parsed.validate()?;
                Ok(parsed)
            }
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => Ok(Self::default()),
            Err(err) => Err(SchemaError::Io(err)),
        }
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct StatePatch {
    #[serde(rename = "hostName")]
    pub host_name: Option<String>,
    pub locale: Option<String>,
    #[serde(rename = "nvidiaEnable")]
    pub nvidia_enable: Option<bool>,
    #[serde(rename = "nvidiaOpen")]
    pub nvidia_open: Option<bool>,
    #[serde(rename = "flatpakEnable")]
    pub flatpak_enable: Option<bool>,
    #[serde(rename = "linyapsEnable")]
    pub linyaps_enable: Option<bool>,
    #[serde(rename = "xwaylandEnable")]
    pub xwayland_enable: Option<bool>,
    #[serde(rename = "greeterMode")]
    pub greeter_mode: Option<String>,
    #[serde(rename = "defaultUser")]
    pub default_user: Option<String>,
    #[serde(rename = "otaChannel")]
    pub ota_channel: Option<String>,
    #[serde(rename = "extraPackages")]
    pub extra_packages: Option<Vec<String>>,
}

impl StatePatch {
    pub fn touched_keys(&self) -> Vec<&'static str> {
        let mut keys = Vec::new();
        if self.host_name.is_some() {
            keys.push("hostName");
        }
        if self.locale.is_some() {
            keys.push("locale");
        }
        if self.nvidia_enable.is_some() {
            keys.push("nvidiaEnable");
        }
        if self.nvidia_open.is_some() {
            keys.push("nvidiaOpen");
        }
        if self.flatpak_enable.is_some() {
            keys.push("flatpakEnable");
        }
        if self.linyaps_enable.is_some() {
            keys.push("linyapsEnable");
        }
        if self.xwayland_enable.is_some() {
            keys.push("xwaylandEnable");
        }
        if self.greeter_mode.is_some() {
            keys.push("greeterMode");
        }
        if self.default_user.is_some() {
            keys.push("defaultUser");
        }
        if self.ota_channel.is_some() {
            keys.push("otaChannel");
        }
        if self.extra_packages.is_some() {
            keys.push("extraPackages");
        }
        keys
    }

    pub fn validate(&self) -> Result<(), SchemaError> {
        if self.touched_keys().is_empty() {
            return Err(SchemaError::EmptyPatch);
        }
        if let Some(ref v) = self.host_name {
            validate_host_name(v)?;
        }
        if let Some(ref v) = self.locale {
            validate_locale(v)?;
        }
        if let Some(ref v) = self.greeter_mode {
            validate_greeter_mode(v)?;
        }
        if let Some(ref v) = self.default_user {
            if !v.is_empty() {
                validate_default_user(v)?;
            }
        }
        if let Some(ref v) = self.ota_channel {
            validate_ota_channel(v)?;
        }
        if let Some(ref pkgs) = self.extra_packages {
            for p in pkgs {
                validate_package_name(p)?;
            }
        }
        Ok(())
    }

    pub fn requires_reboot(&self) -> bool {
        self.nvidia_enable.is_some() || self.nvidia_open.is_some() || self.locale.is_some()
    }
}

pub fn validate_host_name(host: &str) -> Result<(), SchemaError> {
    if host.is_empty()
        || host.len() > 63
        || host.starts_with('-')
        || host.ends_with('-')
        || !host.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-')
    {
        return Err(SchemaError::InvalidHostName(host.to_string()));
    }
    Ok(())
}

pub fn validate_locale(locale: &str) -> Result<(), SchemaError> {
    let Some((lang_country, encoding)) = locale.split_once('.') else {
        return Err(SchemaError::InvalidLocale(locale.to_string()));
    };
    if encoding != "UTF-8" {
        return Err(SchemaError::InvalidLocale(locale.to_string()));
    }
    let Some((lang, country)) = lang_country.split_once('_') else {
        return Err(SchemaError::InvalidLocale(locale.to_string()));
    };
    let valid_lang = (2..=3).contains(&lang.len()) && lang.bytes().all(|b| b.is_ascii_lowercase());
    let valid_country = country.len() == 2 && country.bytes().all(|b| b.is_ascii_uppercase());
    if !valid_lang || !valid_country {
        return Err(SchemaError::InvalidLocale(locale.to_string()));
    }
    Ok(())
}

pub fn validate_greeter_mode(mode: &str) -> Result<(), SchemaError> {
    match mode {
        "session-lock" | "greetd-handoff" => Ok(()),
        other => Err(SchemaError::InvalidGreeterMode(other.to_string())),
    }
}

pub fn validate_ota_channel(channel: &str) -> Result<(), SchemaError> {
    match channel {
        "stable" | "main" | "local" => Ok(()),
        other => Err(SchemaError::InvalidOtaChannel(other.to_string())),
    }
}

pub fn validate_default_user(user: &str) -> Result<(), SchemaError> {
    let mut bytes = user.bytes();
    let Some(first) = bytes.next() else {
        return Err(SchemaError::InvalidDefaultUser(user.to_string()));
    };
    let reserved = matches!(user, "root" | "greeter" | "live" | "nobody");
    let valid = !reserved
        && user.len() <= 32
        && (first.is_ascii_lowercase() || first == b'_')
        && bytes.all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-' || b == b'_');
    if !valid {
        return Err(SchemaError::InvalidDefaultUser(user.to_string()));
    }
    Ok(())
}

pub fn validate_package_name(pkg: &str) -> Result<(), SchemaError> {
    let mut bytes = pkg.bytes();
    let Some(first) = bytes.next() else {
        return Err(SchemaError::InvalidPackageName(pkg.to_string()));
    };
    let valid = pkg.len() <= 64
        && first.is_ascii_alphanumeric()
        && bytes.all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.'));
    if !valid {
        return Err(SchemaError::InvalidPackageName(pkg.to_string()));
    }
    Ok(())
}

pub fn save_state_atomic(path: &Path, state: &ManagedState) -> Result<(), SchemaError> {
    state.validate()?;
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }
    let payload = format!("{}\n", serde_json::to_string_pretty(state)?);
    let tmp = path.with_extension(format!("json.tmp.{}", std::process::id()));
    {
        let mut f = fs::File::create(&tmp)?;
        f.write_all(payload.as_bytes())?;
        f.sync_all()?;
    }
    fs::rename(&tmp, path)?;
    Ok(())
}

pub fn save_raw_atomic(path: &Path, contents: &[u8]) -> Result<(), SchemaError> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }
    let tmp = path.with_extension(format!("json.restore.{}", std::process::id()));
    {
        let mut f = fs::File::create(&tmp)?;
        f.write_all(contents)?;
        f.sync_all()?;
    }
    fs::rename(&tmp, path)?;
    Ok(())
}
