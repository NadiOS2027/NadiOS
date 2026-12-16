//! `nadi-sysd` privileged system daemon (`org.nadios.System1`).

use std::path::PathBuf;

use clap::{ArgAction, Parser};
use nadi_sysd::{
    SYSTEM_BUS_NAME, SYSTEM_OBJECT_PATH,
    dbus::System1Service,
    ota,
    rebuild::{SysdConfig, SysdRuntime},
    schema,
};
use tokio::signal;
use tracing::info;
use tracing_subscriber::EnvFilter;
use zbus::connection::Builder;

#[derive(Debug, Parser)]
#[command(
    name = "nadi-sysd",
    version,
    about = "Nadi OS system configuration daemon (org.nadios.System1)"
)]
struct Cli {
    /// Bind on D-Bus session bus instead of system bus (for isolated testing)
    #[arg(long, action = ArgAction::SetTrue)]
    session_bus: bool,

    /// Path to managed JSON state file
    #[arg(long, default_value = schema::DEFAULT_STATE_PATH)]
    state_file: PathBuf,

    /// Path to user custom.nix override file
    #[arg(long, default_value = schema::DEFAULT_CUSTOM_NIX_PATH)]
    custom_nix: PathBuf,

    /// NixOS flake reference passed to `nixos-rebuild --flake`
    #[arg(long, default_value = "/etc/nadi#nadi")]
    flake_ref: String,

    /// NixOS profiles directory used for generation scanning and rollback
    #[arg(long, default_value = schema::DEFAULT_PROFILES_DIR)]
    profiles_dir: PathBuf,

    /// Custom command (executable + args) replacing `nixos-rebuild` for tests
    #[arg(long, num_args = 1..)]
    rebuild_cmd: Option<Vec<String>>,

    /// Custom command (executable + args) replacing `nix-env`/`switch-to-configuration` for tests
    #[arg(long, num_args = 1..)]
    rollback_cmd: Option<Vec<String>>,

    /// GitHub owner/repo used for OTA update checks and managed flake inputs
    #[arg(long, default_value = ota::DEFAULT_OTA_REPO)]
    ota_repo: String,

    /// Pass `--offline` to `nixos-rebuild`
    #[arg(long, action = ArgAction::SetTrue)]
    offline: bool,

    /// Disable Polkit authorization checks (for local unit/session-bus tests only)
    #[arg(long, action = ArgAction::SetTrue)]
    no_polkit: bool,
}

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    let filter = EnvFilter::try_from_default_env()
        .unwrap_or_else(|_| EnvFilter::new("nadi_sysd=info,zbus=warn"));
    tracing_subscriber::fmt().with_env_filter(filter).init();

    let cli = Cli::parse();
    let cfg = SysdConfig {
        state_file: cli.state_file,
        custom_nix_file: cli.custom_nix,
        flake_ref: cli.flake_ref,
        profiles_dir: cli.profiles_dir,
        rebuild_cmd: cli.rebuild_cmd,
        rollback_cmd: cli.rollback_cmd,
        ota_repo: cli.ota_repo,
        offline: cli.offline,
        polkit_enabled: !cli.no_polkit,
        ..SysdConfig::default()
    };

    let runtime = SysdRuntime::new(cfg);
    let builder = if cli.session_bus {
        Builder::session()?
    } else {
        Builder::system()?
    };

    // Placeholder connection isn't needed before build(); build first, then swap service object or capture conn.
    let conn = builder.name(SYSTEM_BUS_NAME)?.build().await?;
    runtime.set_dbus_connection(conn.clone()).await;
    let svc = System1Service::new(conn.clone(), runtime);
    conn.object_server().at(SYSTEM_OBJECT_PATH, svc).await?;

    info!(
        bus = if cli.session_bus { "session" } else { "system" },
        name = SYSTEM_BUS_NAME,
        path = SYSTEM_OBJECT_PATH,
        "nadi-sysd ready"
    );

    let mut sigterm = signal::unix::signal(signal::unix::SignalKind::terminate())?;
    tokio::select! {
        _ = signal::ctrl_c() => info!("SIGINT received, shutting down nadi-sysd"),
        _ = sigterm.recv() => info!("SIGTERM received, shutting down nadi-sysd"),
    }

    Ok(())
}
