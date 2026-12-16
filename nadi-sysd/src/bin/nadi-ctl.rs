//! `nadi-ctl` CLI client for `org.nadios.System1`.

use std::{process::ExitCode, time::Duration};

use clap::{ArgAction, Parser, Subcommand};
use nadi_sysd::{SYSTEM_BUS_NAME, SYSTEM_OBJECT_PATH};
use serde_json::{Map, Value};
use tokio::time::sleep;
use zbus::Connection;

#[derive(Debug, Parser)]
#[command(name = "nadi-ctl", version, about = "Nadi OS system control CLI")]
struct Cli {
    /// Connect to D-Bus session bus instead of system bus
    #[arg(long, action = ArgAction::SetTrue, global = true)]
    session_bus: bool,

    #[command(subcommand)]
    cmd: Cmd,
}

#[derive(Debug, Subcommand)]
enum Cmd {
    /// Print daemon and active transaction status
    Status {
        #[arg(long, action = ArgAction::SetTrue)]
        json: bool,
    },
    /// Print full managed state snapshot
    State {
        #[arg(long, action = ArgAction::SetTrue)]
        json: bool,
    },
    /// Inspect options overridden by /etc/nadi/custom.nix
    Overrides {
        #[arg(long, action = ArgAction::SetTrue)]
        json: bool,
    },
    /// List available NixOS system generations
    Generations {
        #[arg(long, action = ArgAction::SetTrue)]
        json: bool,
    },
    /// Validate a JSON state patch without applying
    Validate { patch_json: String },
    /// Set a single key in state.json and trigger nixos-rebuild
    Set {
        key: String,
        value: String,
        #[arg(long, default_value = "auto")]
        mode: String,
        #[arg(long, action = ArgAction::SetTrue)]
        wait: bool,
    },
    /// Apply a JSON state patch and trigger nixos-rebuild
    Apply {
        patch_json: String,
        #[arg(long, default_value = "auto")]
        mode: String,
        #[arg(long, action = ArgAction::SetTrue)]
        wait: bool,
    },
    /// Rebuild the current Nadi OS configuration into a new system generation
    Rebuild {
        #[arg(long, default_value = "switch")]
        mode: String,
        #[arg(long, action = ArgAction::SetTrue)]
        wait: bool,
    },
    /// Roll back to a NixOS system generation (0 = previous generation)
    Rollback {
        #[arg(default_value_t = 0)]
        generation: u64,
        #[arg(long, action = ArgAction::SetTrue)]
        wait: bool,
    },
    /// Check GitHub for Nadi OS OTA updates on the active or given channel
    CheckUpdates {
        #[arg(long, default_value = "")]
        channel: String,
        #[arg(long, action = ArgAction::SetTrue)]
        json: bool,
    },
    /// Upgrade Nadi OS via OTA flake update + nixos-rebuild
    Upgrade {
        #[arg(long, default_value = "")]
        channel: String,
        #[arg(long, default_value = "boot")]
        mode: String,
        #[arg(long, action = ArgAction::SetTrue)]
        wait: bool,
    },
}

#[tokio::main]
async fn main() -> anyhow::Result<ExitCode> {
    let cli = Cli::parse();
    let conn = if cli.session_bus {
        Connection::session().await?
    } else {
        Connection::system().await?
    };

    let proxy = zbus::Proxy::new(&conn, SYSTEM_BUS_NAME, SYSTEM_OBJECT_PATH, SYSTEM_BUS_NAME).await?;

    match cli.cmd {
        Cmd::Status { json } => {
            let raw: String = proxy.call("GetState", &()).await?;
            let val: Value = serde_json::from_str(&raw)?;
            if json {
                println!("{}", serde_json::to_string_pretty(&val["job"])?);
            } else {
                println!(
                    "generation={} job_status={} op={} mode={}",
                    val["active_generation"],
                    val["job"]["status"],
                    val["job"]["operation"],
                    val["job"]["mode"]
                );
            }
        }
        Cmd::State { json } => {
            let raw: String = proxy.call("GetState", &()).await?;
            let val: Value = serde_json::from_str(&raw)?;
            println!(
                "{}",
                if json {
                    serde_json::to_string_pretty(&val)?
                } else {
                    serde_json::to_string_pretty(&val["state"])?
                }
            );
        }
        Cmd::Overrides { json } => {
            let raw: String = proxy.call("InspectOverrides", &()).await?;
            let val: Value = serde_json::from_str(&raw)?;
            if json {
                println!("{}", serde_json::to_string_pretty(&val)?);
            } else if let Some(arr) = val.as_array() {
                if arr.is_empty() {
                    println!("No custom.nix overrides active.");
                } else {
                    for item in arr {
                        println!(
                            "{} -> {} ({})",
                            item["key"].as_str().unwrap_or(""),
                            item["nix_option"].as_str().unwrap_or(""),
                            item["source_file"].as_str().unwrap_or("")
                        );
                    }
                }
            }
        }
        Cmd::Generations { json } => {
            let raw: String = proxy.call("ListGenerations", &()).await?;
            let val: Value = serde_json::from_str(&raw)?;
            if json {
                println!("{}", serde_json::to_string_pretty(&val)?);
            } else if let Some(arr) = val.as_array() {
                for g in arr {
                    let active = if g["active"].as_bool() == Some(true) {
                        "*"
                    } else {
                        " "
                    };
                    println!(
                        "{active} gen {}  {}",
                        g["id"],
                        g["nixos_version"].as_str().unwrap_or("")
                    );
                }
            }
        }
        Cmd::Validate { patch_json } => {
            let raw: String = proxy.call("ValidatePatch", &(patch_json.as_str(),)).await?;
            let val: Value = serde_json::from_str(&raw)?;
            println!("{}", serde_json::to_string_pretty(&val)?);
        }
        Cmd::Set {
            key,
            value,
            mode,
            wait,
        } => {
            let parsed_val: Value = match serde_json::from_str(&value) {
                Ok(v) => v,
                Err(_) => Value::String(value),
            };
            let mut map = Map::new();
            map.insert(key, parsed_val);
            let patch_json = serde_json::to_string(&Value::Object(map))?;
            let raw: String = proxy
                .call("ApplyPatch", &(patch_json.as_str(), mode.as_str()))
                .await?;
            println!("{raw}");
            if wait {
                return wait_for_job(&proxy).await;
            }
        }
        Cmd::Apply {
            patch_json,
            mode,
            wait,
        } => {
            let raw: String = proxy
                .call("ApplyPatch", &(patch_json.as_str(), mode.as_str()))
                .await?;
            println!("{raw}");
            if wait {
                return wait_for_job(&proxy).await;
            }
        }
        Cmd::Rebuild { mode, wait } => {
            let raw: String = proxy.call("Rebuild", &(mode.as_str(),)).await?;
            println!("{raw}");
            if wait {
                return wait_for_job(&proxy).await;
            }
        }
        Cmd::Rollback { generation, wait } => {
            let raw: String = proxy.call("Rollback", &(generation,)).await?;
            println!("{raw}");
            if wait {
                return wait_for_job(&proxy).await;
            }
        }
        Cmd::CheckUpdates { channel, json } => {
            let raw: String = proxy.call("CheckUpdates", &(channel.as_str(),)).await?;
            let val: Value = serde_json::from_str(&raw)?;
            if json {
                println!("{}", serde_json::to_string_pretty(&val)?);
            } else {
                println!(
                    "channel={} current={} latest={} target_ref={} update_available={} managed={}",
                    val["channel"].as_str().unwrap_or(""),
                    val["current_version"].as_str().unwrap_or(""),
                    val["latest_version"].as_str().unwrap_or(""),
                    val["target_ref"].as_str().unwrap_or(""),
                    val["update_available"].as_bool().unwrap_or(false),
                    val["flake_managed"].as_bool().unwrap_or(false),
                );
                if let Some(err) = val["error"].as_str() {
                    eprintln!("error: {err}");
                }
            }
        }
        Cmd::Upgrade {
            channel,
            mode,
            wait,
        } => {
            let raw: String = proxy
                .call("UpgradeSystem", &(channel.as_str(), mode.as_str()))
                .await?;
            println!("{raw}");
            if wait {
                return wait_for_job(&proxy).await;
            }
        }
    }

    Ok(ExitCode::SUCCESS)
}

async fn wait_for_job(proxy: &zbus::Proxy<'_>) -> anyhow::Result<ExitCode> {
    loop {
        let raw: String = proxy.call("GetState", &()).await?;
        let val: Value = serde_json::from_str(&raw)?;
        let status = val["job"]["status"].as_str().unwrap_or("unknown");
        match status {
            "succeeded" => {
                println!("{}", serde_json::to_string_pretty(&val["job"])?);
                return Ok(ExitCode::SUCCESS);
            }
            "failed" => {
                eprintln!("{}", serde_json::to_string_pretty(&val["job"])?);
                return Ok(ExitCode::from(1));
            }
            _ => sleep(Duration::from_millis(250)).await,
        }
    }
}
