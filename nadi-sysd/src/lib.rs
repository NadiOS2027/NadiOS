//! Nadi OS system configuration daemon (`nadi-sysd`) and CLI (`nadi-ctl`).
//!
//! Manages structured declarative OS core state (`/etc/nadi/state.json`), detects
//! higher-precedence overrides in `/etc/nadi/custom.nix`, authorizes mutations via
//! Polkit, executes asynchronous `nixos-rebuild` transactions with rollback-on-failure,
//! and supports 1-click NixOS generation rollbacks.

pub mod dbus;
pub mod generations;
pub mod ota;
pub mod overrides;
pub mod polkit;
pub mod rebuild;
pub mod schema;

pub const SYSTEM_BUS_NAME: &str = "org.nadios.System1";
pub const SYSTEM_OBJECT_PATH: &str = "/org/nadios/System1";

#[cfg(test)]
mod tests {
    use std::{fs, os::unix::fs::symlink, time::Duration};

    use tempfile::tempdir;

    use crate::{
        generations::{list_system_generations, resolve_rollback_target},
        ota,
        overrides::inspect_custom_nix,
        rebuild::{JobStatus, SysdConfig, SysdRuntime},
        schema::{ApplyMode, ManagedState, StatePatch, save_state_atomic},
    };

    #[test]
    fn schema_validation_and_apply_mode_selection() {
        let base = ManagedState::default();
        assert!(base.validate().is_ok());

        let valid_patch: StatePatch =
            serde_json::from_str(r#"{"locale":"en_US.UTF-8","xwaylandEnable":true}"#).unwrap();
        assert_eq!(
            ApplyMode::Auto.resolve_nixos_subcommand(&valid_patch),
            "switch"
        );
        let merged = base.apply_patch(&valid_patch).unwrap();
        assert_eq!(merged.locale, "en_US.UTF-8");
        assert!(merged.xwayland_enable);

        let gpu_patch: StatePatch =
            serde_json::from_str(r#"{"nvidiaEnable":true}"#).unwrap();
        assert_eq!(
            ApplyMode::Auto.resolve_nixos_subcommand(&gpu_patch),
            "boot"
        );

        assert!(serde_json::from_str::<StatePatch>(r#"{"unknownKey":1}"#).is_err());

        let bad_host: StatePatch =
            serde_json::from_str(r#"{"hostName":"-bad host-"}"#).unwrap();
        assert!(bad_host.validate().is_err());

        let bad_locale: StatePatch =
            serde_json::from_str(r#"{"locale":"en_US;rm -rf /"}"#).unwrap();
        assert!(bad_locale.validate().is_err());

        let bad_mode: StatePatch =
            serde_json::from_str(r#"{"greeterMode":"evil"}"#).unwrap();
        assert!(bad_mode.validate().is_err());

        let bad_pkg: StatePatch =
            serde_json::from_str(r#"{"extraPackages":["../evil"]}"#).unwrap();
        assert!(bad_pkg.validate().is_err());

        let user_patch: StatePatch =
            serde_json::from_str(r#"{"defaultUser":"alex"}"#).unwrap();
        assert!(user_patch.validate().is_ok());
        assert_eq!(
            base.apply_patch(&user_patch).unwrap().default_user.as_deref(),
            Some("alex")
        );

        let bad_user: StatePatch =
            serde_json::from_str(r#"{"defaultUser":"root"}"#).unwrap();
        assert!(bad_user.validate().is_err());
    }

    #[test]
    fn custom_nix_override_inspector_handles_comments_mkdefault_and_nesting() {
        let dir = tempdir().unwrap();
        let custom = dir.path().join("custom.nix");
        fs::write(
            &custom,
            r#"{ lib, ... }:
{
  # networking.hostName = "commented-out";
  /* i18n.defaultLocale = "fr_FR.UTF-8"; */
  networking.hostName = "workstation";
  nadi = {
    xwayland.enable = true;
    flatpak.enable = lib.mkDefault false;
  };
}
"#,
        )
        .unwrap();

        let overrides = inspect_custom_nix(&custom);
        let keys: Vec<&str> = overrides.iter().map(|o| o.key.as_str()).collect();
        assert_eq!(keys, vec!["hostName", "xwaylandEnable"]);
    }

    #[test]
    fn generation_scanner_identifies_active_and_previous_generations() {
        let dir = tempdir().unwrap();
        let g1 = dir.path().join("system-1-link");
        let g2 = dir.path().join("system-2-link");
        fs::create_dir_all(&g1).unwrap();
        fs::create_dir_all(&g2).unwrap();
        fs::write(g1.join("nixos-version"), "27.05.gen1\n").unwrap();
        fs::write(g2.join("nixos-version"), "27.05.gen2\n").unwrap();
        symlink("system-2-link", dir.path().join("system")).unwrap();

        let gens = list_system_generations(dir.path());
        assert_eq!(gens.len(), 2);
        assert_eq!(gens[0].id, 2);
        assert!(gens[0].active);
        assert_eq!(gens[0].nixos_version, "27.05.gen2");
        assert_eq!(gens[1].id, 1);
        assert!(!gens[1].active);

        let target = resolve_rollback_target(dir.path(), 0).unwrap();
        assert_eq!(target, 1);
    }

    #[tokio::test]
    async fn transaction_engine_commits_success_restores_failure_and_blocks_overrides() {
        let dir = tempdir().unwrap();
        let state_file = dir.path().join("state.json");
        let custom_nix = dir.path().join("custom.nix");
        let profiles_dir = dir.path().join("profiles");
        fs::create_dir_all(&profiles_dir).unwrap();
        save_state_atomic(&state_file, &ManagedState::default()).unwrap();
        fs::write(&custom_nix, "{ ... }: { networking.hostName = \"pinned\"; }\n").unwrap();

        let rt_ok = SysdRuntime::new(SysdConfig {
            state_file: state_file.clone(),
            custom_nix_file: custom_nix.clone(),
            flake_ref: "/etc/nadi#test".to_string(),
            profiles_dir: profiles_dir.clone(),
            rebuild_cmd: Some(vec!["sh".into(), "-c".into(), "echo ok && exit 0".into()]),
            rollback_cmd: Some(vec!["sh".into(), "-c".into(), "echo rb && exit 0".into()]),
            offline: true,
            polkit_enabled: false,
            ..SysdConfig::default()
        });

        // 1. Overridden key rejected before mutation.
        let ov_err = rt_ok
            .start_apply_patch(r#"{"hostName":"other"}"#, "auto")
            .await
            .unwrap_err();
        assert!(ov_err.contains("custom.nix"), "got: {ov_err}");

        // 2. Valid patch runs mock command and persists state.
        rt_ok
            .start_apply_patch(r#"{"locale":"en_US.UTF-8"}"#, "switch")
            .await
            .unwrap();
        for _ in 0..40 {
            if rt_ok.full_snapshot().await.unwrap().job.status != JobStatus::Running {
                break;
            }
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
        let snap = rt_ok.full_snapshot().await.unwrap();
        assert_eq!(snap.job.status, JobStatus::Succeeded);
        assert!(snap.job.job_id >= 1);
        assert_eq!(snap.job.progress_percent, 100);
        assert_eq!(snap.job.stage, "done");
        assert_eq!(snap.state.locale, "en_US.UTF-8");

        // 3. Failing rebuild restores prior state.json atomically.
        let rt_fail = SysdRuntime::new(SysdConfig {
            state_file: state_file.clone(),
            custom_nix_file: custom_nix,
            flake_ref: "/etc/nadi#test".to_string(),
            profiles_dir,
            rebuild_cmd: Some(vec!["sh".into(), "-c".into(), "echo boom >&2 && exit 42".into()]),
            rollback_cmd: None,
            offline: true,
            polkit_enabled: false,
            ..SysdConfig::default()
        });
        rt_fail
            .start_apply_patch(r#"{"xwaylandEnable":true}"#, "switch")
            .await
            .unwrap();
        for _ in 0..40 {
            if rt_fail.full_snapshot().await.unwrap().job.status != JobStatus::Running {
                break;
            }
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
        let fail_snap = rt_fail.full_snapshot().await.unwrap();
        assert_eq!(fail_snap.job.status, JobStatus::Failed);
        assert_eq!(fail_snap.job.stage, "failed");
        assert_eq!(fail_snap.job.exit_code, Some(42));
        assert!(!fail_snap.state.xwayland_enable);
        assert_eq!(fail_snap.state.locale, "en_US.UTF-8");

        // 4. Standalone rebuild runs without mutating state.json and reports Succeeded/Failed cleanly.
        let before_bytes = fs::read(&state_file).unwrap();
        rt_ok.start_rebuild("switch").await.unwrap();
        for _ in 0..40 {
            if rt_ok.full_snapshot().await.unwrap().job.status != JobStatus::Running {
                break;
            }
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
        let rb_snap = rt_ok.full_snapshot().await.unwrap();
        assert_eq!(rb_snap.job.status, JobStatus::Succeeded);
        assert_eq!(rb_snap.job.operation, "rebuild");
        assert_eq!(rb_snap.job.mode, "switch");
        assert_eq!(fs::read(&state_file).unwrap(), before_bytes);

        rt_fail.start_rebuild("switch").await.unwrap();
        for _ in 0..40 {
            if rt_fail.full_snapshot().await.unwrap().job.status != JobStatus::Running {
                break;
            }
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
        let rb_fail_snap = rt_fail.full_snapshot().await.unwrap();
        assert_eq!(rb_fail_snap.job.status, JobStatus::Failed);
        assert_eq!(rb_fail_snap.job.operation, "rebuild");
        assert_eq!(rb_fail_snap.job.exit_code, Some(42));
        assert_eq!(fs::read(&state_file).unwrap(), before_bytes);
    }

    #[test]
    fn ota_schema_backward_compat_and_flake_rendering() {
        // State files predating `otaChannel` load with default "stable".
        let legacy: ManagedState = serde_json::from_str(
            r#"{
                "schema_version": 1,
                "hostName": "nadi",
                "locale": "zh_CN.UTF-8",
                "nvidiaEnable": false,
                "nvidiaOpen": true,
                "flatpakEnable": true,
                "linyapsEnable": true,
                "xwaylandEnable": false,
                "greeterMode": "session-lock",
                "extraPackages": []
            }"#,
        )
        .unwrap();
        assert_eq!(legacy.ota_channel, "stable");
        assert!(legacy.validate().is_ok());

        let bad_ch: StatePatch = serde_json::from_str(r#"{"otaChannel":"nightly"}"#).unwrap();
        assert!(bad_ch.validate().is_err());

        let rendered_main = ota::render_managed_flake_nix("main", "NadiOS2027/NadiOS", "main", "nadi");
        assert!(rendered_main.starts_with(ota::OTA_MANAGED_MARKER));
        assert!(rendered_main.contains("github:NadiOS2027/NadiOS/main"));
        assert!(rendered_main.contains("nadios.cachix.org"));

        let rendered_stable =
            ota::render_managed_flake_nix("stable", "NadiOS2027/NadiOS", "v0.1.0", "nadi");
        assert!(rendered_stable.contains("github:NadiOS2027/NadiOS/v0.1.0"));

        let rendered_local =
            ota::render_managed_flake_nix("local", "NadiOS2027/NadiOS", "local", "nadi");
        assert!(rendered_local.starts_with(ota::OTA_MANAGED_MARKER));
        assert!(rendered_local.contains("path:/var/lib/nadi/sources/nadi"));
    }

    #[tokio::test]
    async fn ota_upgrade_manages_marked_flakes_restores_on_failure_and_respects_custom_flakes() {
        let dir = tempdir().unwrap();
        let flake_dir = dir.path().join("etc-nadi");
        fs::create_dir_all(&flake_dir).unwrap();
        let state_file = flake_dir.join("state.json");
        let custom_nix = flake_dir.join("custom.nix");
        let flake_nix = flake_dir.join("flake.nix");
        let flake_lock = flake_dir.join("flake.lock");
        let profiles_dir = dir.path().join("profiles");
        fs::create_dir_all(&profiles_dir).unwrap();

        save_state_atomic(&state_file, &ManagedState::default()).unwrap();
        fs::write(&custom_nix, "{ ... }: {}\n").unwrap();
        let initial_flake =
            ota::render_managed_flake_nix("local", "NadiOS2027/NadiOS", "local", "nadi");
        fs::write(&flake_nix, &initial_flake).unwrap();
        let initial_lock = r#"{"nodes":{"nadi":{"locked":{"narHash":"sha256-abc","type":"path"}}},"version":7}"#;
        fs::write(&flake_lock, initial_lock).unwrap();

        // 1. Failing rebuild restores original flake.nix, flake.lock, and state.json.
        let rt_fail = SysdRuntime::new(SysdConfig {
            state_file: state_file.clone(),
            custom_nix_file: custom_nix.clone(),
            flake_ref: format!("{}#nadi", flake_dir.display()),
            profiles_dir: profiles_dir.clone(),
            flake_update_cmd: Some(vec![
                "sh".into(),
                "-c".into(),
                "printf '{\"updated\":true}' > \"$NADI_FLAKE_DIR/flake.lock\"".into(),
            ]),
            rebuild_cmd: Some(vec!["sh".into(), "-c".into(), "exit 7".into()]),
            offline: true,
            polkit_enabled: false,
            ..SysdConfig::default()
        });
        rt_fail.start_upgrade("local", "boot").await.unwrap();
        for _ in 0..40 {
            if rt_fail.full_snapshot().await.unwrap().job.status != JobStatus::Running {
                break;
            }
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
        let fail_snap = rt_fail.full_snapshot().await.unwrap();
        assert_eq!(fail_snap.job.status, JobStatus::Failed);
        assert_eq!(fail_snap.state.ota_channel, "stable");
        assert_eq!(fs::read_to_string(&flake_nix).unwrap(), initial_flake);
        assert_eq!(fs::read_to_string(&flake_lock).unwrap(), initial_lock);

        // 2. Successful upgrade on unmanaged custom flake.nix leaves flake.nix untouched.
        let custom_flake = "{\n  # hand-authored user flake\n  inputs.nadi.url = \"github:custom/fork\";\n}\n";
        fs::write(&flake_nix, custom_flake).unwrap();
        let rt_custom = SysdRuntime::new(SysdConfig {
            state_file: state_file.clone(),
            custom_nix_file: custom_nix,
            flake_ref: format!("{}#nadi", flake_dir.display()),
            profiles_dir,
            flake_update_cmd: Some(vec!["sh".into(), "-c".into(), "exit 0".into()]),
            rebuild_cmd: Some(vec!["sh".into(), "-c".into(), "exit 0".into()]),
            offline: true,
            polkit_enabled: false,
            ..SysdConfig::default()
        });
        rt_custom.start_upgrade("local", "boot").await.unwrap();
        for _ in 0..40 {
            if rt_custom.full_snapshot().await.unwrap().job.status != JobStatus::Running {
                break;
            }
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
        let ok_snap = rt_custom.full_snapshot().await.unwrap();
        assert_eq!(ok_snap.job.status, JobStatus::Succeeded);
        assert_eq!(ok_snap.state.ota_channel, "local");
        assert_eq!(fs::read_to_string(&flake_nix).unwrap(), custom_flake);
    }
}
