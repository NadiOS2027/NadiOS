//! Asynchronous `nixos-rebuild` / generation rollback transaction engine with failure restore.

use std::{
    fs,
    path::{Path, PathBuf},
    process::Stdio,
    sync::{
        Arc,
        atomic::{AtomicU64, Ordering},
    },
};

use serde::{Deserialize, Serialize};
use tokio::{
    io::{AsyncBufReadExt, BufReader},
    process::Command,
    sync::{Mutex, RwLock},
};
use tracing::{error, info, warn};
use zbus::{Connection, object_server::SignalEmitter};

use crate::{
    SYSTEM_OBJECT_PATH,
    dbus::System1Service,
    generations::{self, GenerationInfo},
    overrides::{self, OverrideInfo},
    schema::{
        self, ApplyMode, ManagedState, StatePatch, save_raw_atomic, save_state_atomic,
    },
};

const MAX_LOG_LINES: usize = 200;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum JobStatus {
    Idle,
    Running,
    Succeeded,
    Failed,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct JobSnapshot {
    pub job_id: u64,
    pub status: JobStatus,
    pub operation: String,
    pub mode: String,
    pub stage: String,
    pub progress_percent: u8,
    pub target_generation: Option<u64>,
    pub requires_reboot: bool,
    pub exit_code: Option<i32>,
    pub log_lines: Vec<String>,
    pub last_error: Option<String>,
}

impl Default for JobSnapshot {
    fn default() -> Self {
        Self {
            job_id: 0,
            status: JobStatus::Idle,
            operation: "none".to_string(),
            mode: String::new(),
            stage: "idle".to_string(),
            progress_percent: 0,
            target_generation: None,
            requires_reboot: false,
            exit_code: None,
            log_lines: Vec::new(),
            last_error: None,
        }
    }
}

#[derive(Debug, Default)]
struct ProgressTracker {
    total_derivations: Option<usize>,
    built_derivations: usize,
}

#[derive(Debug, Clone)]
pub struct SysdConfig {
    pub state_file: PathBuf,
    pub custom_nix_file: PathBuf,
    pub flake_ref: String,
    pub profiles_dir: PathBuf,
    pub rebuild_cmd: Option<Vec<String>>,
    pub rollback_cmd: Option<Vec<String>>,
    pub offline: bool,
    pub polkit_enabled: bool,
}

impl Default for SysdConfig {
    fn default() -> Self {
        Self {
            state_file: PathBuf::from(schema::DEFAULT_STATE_PATH),
            custom_nix_file: PathBuf::from(schema::DEFAULT_CUSTOM_NIX_PATH),
            flake_ref: "/etc/nadi#nadi".to_string(),
            profiles_dir: PathBuf::from(schema::DEFAULT_PROFILES_DIR),
            rebuild_cmd: None,
            rollback_cmd: None,
            offline: false,
            polkit_enabled: true,
        }
    }
}

#[derive(Debug, Clone, Serialize)]
pub struct FullStateSnapshot {
    pub state: ManagedState,
    pub overrides: Vec<OverrideInfo>,
    pub generations: Vec<GenerationInfo>,
    pub active_generation: Option<u64>,
    pub job: JobSnapshot,
    pub flake_ref: String,
    pub state_file: String,
    pub custom_nix_file: String,
}

#[derive(Debug, Clone)]
pub struct SysdRuntime {
    pub config: SysdConfig,
    tx_lock: Arc<Mutex<()>>,
    next_job_id: Arc<AtomicU64>,
    progress_tracker: Arc<Mutex<ProgressTracker>>,
    job: Arc<RwLock<JobSnapshot>>,
    dbus_conn: Arc<RwLock<Option<Connection>>>,
}

impl SysdRuntime {
    pub fn new(config: SysdConfig) -> Self {
        Self {
            config,
            tx_lock: Arc::new(Mutex::new(())),
            next_job_id: Arc::new(AtomicU64::new(0)),
            progress_tracker: Arc::new(Mutex::new(ProgressTracker::default())),
            job: Arc::new(RwLock::new(JobSnapshot::default())),
            dbus_conn: Arc::new(RwLock::new(None)),
        }
    }

    pub async fn set_dbus_connection(&self, conn: Connection) {
        *self.dbus_conn.write().await = Some(conn);
    }

    pub async fn full_snapshot(&self) -> Result<FullStateSnapshot, String> {
        let state = ManagedState::load_or_default(&self.config.state_file)
            .map_err(|err| format!("failed loading state: {err}"))?;
        let overrides = overrides::inspect_custom_nix(&self.config.custom_nix_file);
        let gens = generations::list_system_generations(&self.config.profiles_dir);
        let active_generation = gens.iter().find(|g| g.active).map(|g| g.id);
        let job = self.job.read().await.clone();
        Ok(FullStateSnapshot {
            state,
            overrides,
            generations: gens,
            active_generation,
            job,
            flake_ref: self.config.flake_ref.clone(),
            state_file: self.config.state_file.display().to_string(),
            custom_nix_file: self.config.custom_nix_file.display().to_string(),
        })
    }

    pub fn validate_patch_only(&self, patch_json: &str) -> Result<ManagedState, String> {
        let patch: StatePatch =
            serde_json::from_str(patch_json).map_err(|err| format!("invalid patch JSON: {err}"))?;
        let current = ManagedState::load_or_default(&self.config.state_file)
            .map_err(|err| format!("failed loading current state: {err}"))?;
        let overrides = overrides::inspect_custom_nix(&self.config.custom_nix_file);
        check_patch_against_overrides(&patch, &overrides)?;
        current
            .apply_patch(&patch)
            .map_err(|err| format!("schema validation failed: {err}"))
    }

    pub async fn start_apply_patch(
        &self,
        patch_json: &str,
        mode_raw: &str,
    ) -> Result<JobSnapshot, String> {
        let mode = ApplyMode::parse(mode_raw)?;
        let patch: StatePatch =
            serde_json::from_str(patch_json).map_err(|err| format!("invalid patch JSON: {err}"))?;
        let current = ManagedState::load_or_default(&self.config.state_file)
            .map_err(|err| format!("failed loading current state: {err}"))?;
        let overrides = overrides::inspect_custom_nix(&self.config.custom_nix_file);
        check_patch_against_overrides(&patch, &overrides)?;
        let next = current
            .apply_patch(&patch)
            .map_err(|err| format!("schema validation failed: {err}"))?;

        let guard = Arc::clone(&self.tx_lock)
            .try_lock_owned()
            .map_err(|_| "another rebuild or rollback transaction is already running".to_string())?;

        let backup = fs::read(&self.config.state_file).ok();
        save_state_atomic(&self.config.state_file, &next)
            .map_err(|err| format!("failed saving {}: {err}", self.config.state_file.display()))?;

        let subcommand = mode.resolve_nixos_subcommand(&patch);
        let initial_job = self
            .spawn_rebuild_transaction(
                guard,
                "apply",
                subcommand,
                patch.requires_reboot(),
                format!("Applying validated Nadi OS configuration ({subcommand})"),
                Some(backup),
            )
            .await;

        Ok(initial_job)
    }

    pub async fn start_rebuild(&self, mode_raw: &str) -> Result<JobSnapshot, String> {
        let mode = ApplyMode::parse(mode_raw)?;
        let _current = ManagedState::load_or_default(&self.config.state_file)
            .map_err(|err| format!("failed loading current state: {err}"))?;

        let guard = Arc::clone(&self.tx_lock)
            .try_lock_owned()
            .map_err(|_| "another rebuild or rollback transaction is already running".to_string())?;

        let subcommand = match mode {
            ApplyMode::Auto | ApplyMode::Switch => "switch",
            ApplyMode::Boot => "boot",
            ApplyMode::Test => "test",
            ApplyMode::DryActivate => "dry-activate",
        };
        let initial_job = self
            .spawn_rebuild_transaction(
                guard,
                "rebuild",
                subcommand,
                subcommand == "boot",
                format!("Updating Nadi OS system generation ({subcommand})"),
                None,
            )
            .await;

        Ok(initial_job)
    }

    async fn spawn_rebuild_transaction(
        &self,
        guard: tokio::sync::OwnedMutexGuard<()>,
        operation: &'static str,
        subcommand: &'static str,
        requires_reboot: bool,
        initial_log: String,
        restore_backup: Option<Option<Vec<u8>>>,
    ) -> JobSnapshot {
        let job_id = self.next_job_id.fetch_add(1, Ordering::Relaxed) + 1;
        *self.progress_tracker.lock().await = ProgressTracker::default();
        let initial_job = JobSnapshot {
            job_id,
            status: JobStatus::Running,
            operation: operation.to_string(),
            mode: subcommand.to_string(),
            stage: "preparing".to_string(),
            progress_percent: 5,
            target_generation: None,
            requires_reboot,
            exit_code: None,
            log_lines: vec![initial_log],
            last_error: None,
        };
        *self.job.write().await = initial_job.clone();
        self.emit_signals().await;

        let rt = self.clone();
        tokio::spawn(async move {
            let _lock = guard;
            let mut cmd = build_rebuild_command(&rt.config, subcommand);
            let outcome = rt.run_logged_command(&mut cmd).await;
            match outcome {
                Ok(0) => {
                    info!(mode = %subcommand, operation, "nixos-rebuild transaction succeeded");
                    let gens = generations::list_system_generations(&rt.config.profiles_dir);
                    let active = gens.iter().find(|g| g.active).map(|g| g.id);
                    let mut job = rt.job.write().await;
                    job.status = JobStatus::Succeeded;
                    job.stage = "done".to_string();
                    job.progress_percent = 100;
                    job.target_generation = active;
                    job.exit_code = Some(0);
                    job.last_error = None;
                }
                Ok(code) => {
                    let msg = format!("System generation rebuild ({subcommand}) exited with status {code}");
                    if let Some(ref backup) = restore_backup {
                        error!("{msg}; restoring previous state.json");
                        restore_state_backup(&rt.config.state_file, backup.as_deref());
                    } else {
                        error!("{msg}");
                    }
                    let mut job = rt.job.write().await;
                    job.status = JobStatus::Failed;
                    job.stage = "failed".to_string();
                    job.exit_code = Some(code);
                    job.last_error = Some(msg);
                }
                Err(err) => {
                    let msg = format!("Failed executing system generation rebuild ({subcommand}): {err}");
                    if let Some(ref backup) = restore_backup {
                        error!("{msg}; restoring previous state.json");
                        restore_state_backup(&rt.config.state_file, backup.as_deref());
                    } else {
                        error!("{msg}");
                    }
                    let mut job = rt.job.write().await;
                    job.status = JobStatus::Failed;
                    job.stage = "failed".to_string();
                    job.exit_code = Some(-1);
                    job.last_error = Some(msg);
                }
            }
            rt.emit_signals().await;
        });

        initial_job
    }

    pub async fn start_rollback(&self, requested_gen: u64) -> Result<JobSnapshot, String> {
        let target_gen =
            generations::resolve_rollback_target(&self.config.profiles_dir, requested_gen)?;

        let guard = Arc::clone(&self.tx_lock)
            .try_lock_owned()
            .map_err(|_| "another rebuild or rollback transaction is already running".to_string())?;

        let job_id = self.next_job_id.fetch_add(1, Ordering::Relaxed) + 1;
        *self.progress_tracker.lock().await = ProgressTracker::default();
        let initial_job = JobSnapshot {
            job_id,
            status: JobStatus::Running,
            operation: "rollback".to_string(),
            mode: "switch".to_string(),
            stage: "rolling_back".to_string(),
            progress_percent: 15,
            target_generation: Some(target_gen),
            requires_reboot: false,
            exit_code: None,
            log_lines: vec![format!("Rolling back Nadi OS system profile to generation {target_gen}")],
            last_error: None,
        };
        *self.job.write().await = initial_job.clone();
        self.emit_signals().await;

        let rt = self.clone();
        tokio::spawn(async move {
            let _lock = guard;
            let outcome = rt.execute_rollback_steps(target_gen).await;
            match outcome {
                Ok(0) => {
                    info!(generation = target_gen, "NixOS generation rollback succeeded");
                    let mut job = rt.job.write().await;
                    job.status = JobStatus::Succeeded;
                    job.stage = "done".to_string();
                    job.progress_percent = 100;
                    job.target_generation = Some(target_gen);
                    job.exit_code = Some(0);
                    job.last_error = None;
                }
                Ok(code) => {
                    let msg = format!("rollback to generation {target_gen} exited with status {code}");
                    error!("{msg}");
                    let mut job = rt.job.write().await;
                    job.status = JobStatus::Failed;
                    job.stage = "failed".to_string();
                    job.exit_code = Some(code);
                    job.last_error = Some(msg);
                }
                Err(err) => {
                    let msg = format!("failed rolling back to generation {target_gen}: {err}");
                    error!("{msg}");
                    let mut job = rt.job.write().await;
                    job.status = JobStatus::Failed;
                    job.stage = "failed".to_string();
                    job.exit_code = Some(-1);
                    job.last_error = Some(msg);
                }
            }
            rt.emit_signals().await;
        });

        Ok(initial_job)
    }

    async fn execute_rollback_steps(&self, target_gen: u64) -> Result<i32, String> {
        if let Some(ref custom) = self.config.rollback_cmd {
            let mut cmd = command_from_slice(custom)?;
            cmd.env("NADI_ROLLBACK_GEN", target_gen.to_string())
                .env(
                    "NADI_PROFILES_DIR",
                    self.config.profiles_dir.display().to_string(),
                )
                .env("NADI_STATE_FILE", self.config.state_file.display().to_string());
            return self.run_logged_command(&mut cmd).await;
        }

        let profile_system = self.config.profiles_dir.join("system");
        let mut switch_gen_cmd = Command::new("nix-env");
        switch_gen_cmd
            .arg("-p")
            .arg(&profile_system)
            .arg("--switch-generation")
            .arg(target_gen.to_string());
        let rc = self.run_logged_command(&mut switch_gen_cmd).await?;
        if rc != 0 {
            return Ok(rc);
        }

        let switch_to_cfg = self
            .config
            .profiles_dir
            .join(format!("system-{target_gen}-link"))
            .join("bin")
            .join("switch-to-configuration");
        let mut activate_cmd = Command::new(&switch_to_cfg);
        activate_cmd.arg("switch");
        self.run_logged_command(&mut activate_cmd).await
    }

    async fn run_logged_command(&self, cmd: &mut Command) -> Result<i32, String> {
        cmd.stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());

        let mut child = cmd
            .spawn()
            .map_err(|err| format!("spawn failed: {err}"))?;

        let stdout = child.stdout.take();
        let stderr = child.stderr.take();

        let job_out = Arc::clone(&self.job);
        let tracker_out = Arc::clone(&self.progress_tracker);
        let rt_out = self.clone();
        let h_out = tokio::spawn(async move {
            if let Some(out) = stdout {
                let mut lines = BufReader::new(out).lines();
                while let Ok(Some(line)) = lines.next_line().await {
                    push_job_log(&job_out, &tracker_out, line).await;
                    rt_out.emit_job_only().await;
                }
            }
        });

        let job_err = Arc::clone(&self.job);
        let tracker_err = Arc::clone(&self.progress_tracker);
        let rt_err = self.clone();
        let h_err = tokio::spawn(async move {
            if let Some(err_stream) = stderr {
                let mut lines = BufReader::new(err_stream).lines();
                while let Ok(Some(line)) = lines.next_line().await {
                    push_job_log(&job_err, &tracker_err, line).await;
                    rt_err.emit_job_only().await;
                }
            }
        });

        let status = child
            .wait()
            .await
            .map_err(|err| format!("wait failed: {err}"))?;
        let _ = h_out.await;
        let _ = h_err.await;
        Ok(status.code().unwrap_or(1))
    }

    async fn emit_job_only(&self) {
        let Some(conn) = self.dbus_conn.read().await.clone() else {
            return;
        };
        let Ok(emitter) = SignalEmitter::new(&conn, SYSTEM_OBJECT_PATH) else {
            return;
        };
        if let Ok(job_json) = serde_json::to_string(&*self.job.read().await) {
            let _ = System1Service::job_updated(&emitter, &job_json).await;
        }
    }

    async fn emit_signals(&self) {
        let Some(conn) = self.dbus_conn.read().await.clone() else {
            return;
        };
        let Ok(emitter) = SignalEmitter::new(&conn, SYSTEM_OBJECT_PATH) else {
            return;
        };
        if let Ok(job_json) = serde_json::to_string(&*self.job.read().await) {
            let _ = System1Service::job_updated(&emitter, &job_json).await;
        }
        if let Ok(full) = self.full_snapshot().await
            && let Ok(state_json) = serde_json::to_string(&full)
        {
            let _ = System1Service::state_changed(&emitter, &state_json).await;
        }
    }
}

fn check_patch_against_overrides(
    patch: &StatePatch,
    overrides: &[OverrideInfo],
) -> Result<(), String> {
    let touched = patch.touched_keys();
    for ov in overrides {
        if touched.contains(&ov.key.as_str()) {
            return Err(format!(
                "option '{}' is overridden by `{}` in {} and cannot be modified via state.json",
                ov.key, ov.nix_option, ov.source_file
            ));
        }
    }
    Ok(())
}

fn build_rebuild_command(cfg: &SysdConfig, subcommand: &str) -> Command {
    if let Some(ref custom) = cfg.rebuild_cmd {
        let mut cmd = Command::new(&custom[0]);
        if custom.len() > 1 {
            cmd.args(&custom[1..]);
        }
        cmd.env("NADI_STATE_FILE", cfg.state_file.display().to_string())
            .env("NADI_APPLY_MODE", subcommand)
            .env("NADI_FLAKE_REF", &cfg.flake_ref)
            .env("NADI_PROFILES_DIR", cfg.profiles_dir.display().to_string());
        return cmd;
    }

    let mut cmd = Command::new("nixos-rebuild");
    cmd.arg(subcommand)
        .arg("--flake")
        .arg(&cfg.flake_ref);
    if cfg.offline {
        cmd.arg("--offline");
    }
    cmd
}

fn command_from_slice(parts: &[String]) -> Result<Command, String> {
    let Some(program) = parts.first() else {
        return Err("empty override command".to_string());
    };
    let mut cmd = Command::new(program);
    if parts.len() > 1 {
        cmd.args(&parts[1..]);
    }
    Ok(cmd)
}

fn restore_state_backup(state_file: &Path, backup: Option<&[u8]>) {
    match backup {
        Some(bytes) => {
            if let Err(err) = save_raw_atomic(state_file, bytes) {
                warn!(?err, "failed restoring state.json backup");
            }
        }
        None => {
            let _ = fs::remove_file(state_file);
        }
    }
}

fn parse_derivation_count(line: &str) -> Option<usize> {
    let idx = line.find("these ")?;
    let rest = &line[idx + "these ".len()..];
    let digits_end = rest.find(|c: char| !c.is_ascii_digit())?;
    let count: usize = rest[..digits_end].parse().ok()?;
    let after = rest[digits_end..].trim_start();
    if after.starts_with("derivation") && count > 0 {
        Some(count)
    } else {
        None
    }
}

fn update_job_progress_for_line(
    job: &mut JobSnapshot,
    tracker: &mut ProgressTracker,
    line: &str,
) {
    let lower = line.to_ascii_lowercase();
    if let Some(n) = parse_derivation_count(&lower) {
        tracker.total_derivations = Some(n);
        job.stage = "building".to_string();
        job.progress_percent = job.progress_percent.max(30);
    } else if lower.contains("building '/nix/store/") {
        tracker.built_derivations = tracker.built_derivations.saturating_add(1);
        job.stage = "building".to_string();
        let next_pct = if let Some(total) = tracker.total_derivations {
            let ratio = (tracker.built_derivations.min(total) * 48) / total.max(1);
            (30 + ratio).min(78) as u8
        } else {
            job.progress_percent.max(28).saturating_add(2).min(78)
        };
        job.progress_percent = job.progress_percent.max(next_pct);
    } else if lower.contains("activating the configuration")
        || lower.contains("setting up /etc")
        || lower.contains("reloading")
        || lower.contains("stopping the following units")
        || lower.contains("starting the following units")
        || lower.contains("updating grub")
        || lower.contains("systemd-boot")
    {
        job.stage = "activating".to_string();
        job.progress_percent = job.progress_percent.max(85);
    } else if lower.contains("building the system configuration")
        || lower.contains("evaluating")
        || lower.contains("copying")
    {
        if job.stage == "preparing" {
            job.stage = "evaluating".to_string();
        }
        job.progress_percent = job.progress_percent.max(20);
    }
}

async fn push_job_log(
    job_lock: &Arc<RwLock<JobSnapshot>>,
    tracker_lock: &Arc<Mutex<ProgressTracker>>,
    line: String,
) {
    let mut tracker = tracker_lock.lock().await;
    let mut job = job_lock.write().await;
    update_job_progress_for_line(&mut job, &mut tracker, &line);
    job.log_lines.push(line);
    if job.log_lines.len() > MAX_LOG_LINES {
        let drop_n = job.log_lines.len() - MAX_LOG_LINES;
        job.log_lines.drain(0..drop_n);
    }
}
