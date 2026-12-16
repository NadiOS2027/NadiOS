//! Inspect `/etc/nadi/custom.nix` for explicit overrides that shadow `state.json`.

use std::{collections::BTreeSet, fs, path::Path};

use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct OverrideInfo {
    pub key: String,
    pub nix_option: String,
    pub source_file: String,
    pub reason: String,
}

const MANAGED_MAPPINGS: &[(&str, &str)] = &[
    ("hostName", "networking.hostName"),
    ("locale", "i18n.defaultLocale"),
    ("nvidiaEnable", "nadi.hardware.nvidia.enable"),
    ("nvidiaOpen", "nadi.hardware.nvidia.open"),
    ("flatpakEnable", "nadi.flatpak.enable"),
    ("linyapsEnable", "nadi.linyaps.enable"),
    ("xwaylandEnable", "nadi.xwayland.enable"),
    ("greeterMode", "nadi.greeter.mode"),
    ("defaultUser", "nadi.greeter.defaultUser"),
    ("otaChannel", "nadi.ota.channel"),
];

/// Strip Nix `# ...` line comments and `/* ... */` block comments while preserving string literals.
fn strip_nix_comments(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = String::with_capacity(input.len());
    let mut i = 0;
    let mut in_string = false;
    let mut escaped = false;

    while i < bytes.len() {
        let ch = bytes[i] as char;
        if in_string {
            out.push(ch);
            if escaped {
                escaped = false;
            } else if ch == '\\' {
                escaped = true;
            } else if ch == '"' {
                in_string = false;
            }
            i += 1;
            continue;
        }

        if ch == '"' {
            in_string = true;
            out.push(ch);
            i += 1;
            continue;
        }

        if ch == '#' {
            while i < bytes.len() && bytes[i] != b'\n' {
                i += 1;
            }
            continue;
        }

        if ch == '/' && i + 1 < bytes.len() && bytes[i + 1] == b'*' {
            i += 2;
            while i + 1 < bytes.len() && !(bytes[i] == b'*' && bytes[i + 1] == b'/') {
                if bytes[i] == b'\n' {
                    out.push('\n');
                }
                i += 1;
            }
            i = (i + 2).min(bytes.len());
            out.push(' ');
            continue;
        }

        out.push(ch);
        i += 1;
    }

    out
}

/// Extract non-`mkDefault` assigned Nix option paths (e.g. `networking.hostName`) from attrset syntax.
fn collect_assigned_nix_options(nix_src: &str) -> BTreeSet<String> {
    let stripped = strip_nix_comments(nix_src);
    let mut options = BTreeSet::new();
    let chars: Vec<char> = stripped.chars().collect();
    scan_attrset(&chars, 0, &mut Vec::new(), &mut options);
    options
}

fn scan_attrset(
    chars: &[char],
    start: usize,
    prefix: &mut Vec<String>,
    out: &mut BTreeSet<String>,
) -> usize {
    let mut i = start;
    while i < chars.len() {
        i = skip_ws(chars, i);
        if i >= chars.len() {
            break;
        }
        if chars[i] == '}' {
            return i + 1;
        }
        if let Some((lhs_parts, next_i)) = read_lhs_attrpath(chars, i) {
            let eq_i = skip_ws(chars, next_i);
            if eq_i < chars.len() && chars[eq_i] == '=' {
                let rhs_start = skip_ws(chars, eq_i + 1);
                if rhs_start < chars.len() && chars[rhs_start] == '{' {
                    let prev_len = prefix.len();
                    prefix.extend(lhs_parts);
                    let after_brace = scan_attrset(chars, rhs_start + 1, prefix, out);
                    prefix.truncate(prev_len);
                    i = skip_ws(chars, after_brace);
                    if i < chars.len() && chars[i] == ';' {
                        i += 1;
                    }
                    continue;
                }

                let (rhs_text, after_semi) = read_until_semicolon(chars, rhs_start);
                if !rhs_text.contains("lib.mkDefault") {
                    let mut full_parts = prefix.clone();
                    full_parts.extend(lhs_parts);
                    out.insert(full_parts.join("."));
                }
                i = after_semi;
                continue;
            }
        }
        if chars[i] == '{' {
            i = scan_attrset(chars, i + 1, prefix, out);
        } else {
            i += 1;
        }
    }
    i
}

fn skip_ws(chars: &[char], mut i: usize) -> usize {
    while i < chars.len() && chars[i].is_whitespace() {
        i += 1;
    }
    i
}

fn is_ident_char(c: char) -> bool {
    c.is_ascii_alphanumeric() || c == '_' || c == '-'
}

fn read_lhs_attrpath(chars: &[char], start: usize) -> Option<(Vec<String>, usize)> {
    let mut i = start;
    let mut parts = Vec::new();
    loop {
        let word_start = i;
        while i < chars.len() && is_ident_char(chars[i]) {
            i += 1;
        }
        if i == word_start {
            return None;
        }
        let word: String = chars[word_start..i].iter().collect();
        parts.push(word);
        let after_ws = skip_ws(chars, i);
        if after_ws < chars.len() && chars[after_ws] == '.' {
            i = skip_ws(chars, after_ws + 1);
            continue;
        }
        return Some((parts, after_ws));
    }
}

fn read_until_semicolon(chars: &[char], start: usize) -> (String, usize) {
    let mut i = start;
    let mut depth = 0usize;
    let mut in_string = false;
    let mut escaped = false;
    let mut text = String::new();

    while i < chars.len() {
        let c = chars[i];
        text.push(c);
        if in_string {
            if escaped {
                escaped = false;
            } else if c == '\\' {
                escaped = true;
            } else if c == '"' {
                in_string = false;
            }
            i += 1;
            continue;
        }
        match c {
            '"' => in_string = true,
            '{' | '(' | '[' => depth += 1,
            '}' | ')' | ']' => depth = depth.saturating_sub(1),
            ';' if depth == 0 => {
                return (text, i + 1);
            }
            _ => {}
        }
        i += 1;
    }
    (text, i)
}

pub fn inspect_custom_nix(path: &Path) -> Vec<OverrideInfo> {
    let Ok(raw) = fs::read_to_string(path) else {
        return Vec::new();
    };
    let assigned = collect_assigned_nix_options(&raw);
    let source = path.display().to_string();

    MANAGED_MAPPINGS
        .iter()
        .filter(|(_, nix_opt)| assigned.contains(*nix_opt))
        .map(|(key, nix_opt)| OverrideInfo {
            key: (*key).to_string(),
            nix_option: (*nix_opt).to_string(),
            source_file: source.clone(),
            reason: format!("Assigned `{nix_opt}` directly in {source} (higher precedence than state.json `lib.mkDefault`)"),
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn custom_template_reports_zero_false_positive_overrides() {
        let embedded_sample = r#"
# nixpkgs.config.allowUnfree = true;
{ config, lib, pkgs, ... }:
{
  environment.systemPackages = with pkgs; [
    # htop
    # vscode
  ];
  # networking.hostName = "my-nadi";
  # i18n.defaultLocale = "en_US.UTF-8";
  # nadi.hardware.nvidia.enable = true;
}
"#;
        let dir = std::env::temp_dir();
        let sample_file = dir.join("nadi-custom-template-test.nix");
        fs::write(&sample_file, embedded_sample).expect("write embedded sample");
        let sample_overrides = inspect_custom_nix(&sample_file);
        let _ = fs::remove_file(&sample_file);
        assert!(
            sample_overrides.is_empty(),
            "expected 0 overrides in embedded sample, found: {sample_overrides:?}"
        );

        let template_path =
            Path::new(env!("CARGO_MANIFEST_DIR")).join("../profiles/custom-template.nix");
        if template_path.is_file() {
            let overrides = inspect_custom_nix(&template_path);
            assert!(
                overrides.is_empty(),
                "expected 0 overrides in custom-template.nix, found: {overrides:?}"
            );
        }
    }
}
