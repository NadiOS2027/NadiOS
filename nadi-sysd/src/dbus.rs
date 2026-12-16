//! `org.nadios.System1` D-Bus service interface.

use zbus::{
    Connection, fdo, interface,
    message::Header,
    object_server::SignalEmitter,
};

use crate::{
    generations, overrides,
    polkit::{ACTION_MANAGE, ACTION_ROLLBACK, check_caller_authorized},
    rebuild::SysdRuntime,
};

#[derive(Clone)]
pub struct System1Service {
    conn: Connection,
    runtime: SysdRuntime,
}

impl System1Service {
    pub fn new(conn: Connection, runtime: SysdRuntime) -> Self {
        Self { conn, runtime }
    }
}

#[interface(name = "org.nadios.System1")]
impl System1Service {
    pub async fn get_state(&self) -> fdo::Result<String> {
        let snap = self
            .runtime
            .full_snapshot()
            .await
            .map_err(fdo::Error::Failed)?;
        serde_json::to_string(&snap).map_err(|err| fdo::Error::Failed(err.to_string()))
    }

    pub async fn validate_patch(&self, patch_json: &str) -> fdo::Result<String> {
        let next = self
            .runtime
            .validate_patch_only(patch_json)
            .map_err(fdo::Error::InvalidArgs)?;
        serde_json::to_string(&next).map_err(|err| fdo::Error::Failed(err.to_string()))
    }

    pub async fn apply_patch(
        &self,
        #[zbus(header)] hdr: Header<'_>,
        patch_json: &str,
        mode: &str,
    ) -> fdo::Result<String> {
        check_caller_authorized(
            &self.conn,
            &hdr,
            ACTION_MANAGE,
            self.runtime.config.polkit_enabled,
        )
        .await
        .map_err(fdo::Error::AccessDenied)?;

        let job = self
            .runtime
            .start_apply_patch(patch_json, mode)
            .await
            .map_err(fdo::Error::Failed)?;
        serde_json::to_string(&job).map_err(|err| fdo::Error::Failed(err.to_string()))
    }

    pub async fn rebuild(
        &self,
        #[zbus(header)] hdr: Header<'_>,
        mode: &str,
    ) -> fdo::Result<String> {
        check_caller_authorized(
            &self.conn,
            &hdr,
            ACTION_MANAGE,
            self.runtime.config.polkit_enabled,
        )
        .await
        .map_err(fdo::Error::AccessDenied)?;

        let job = self
            .runtime
            .start_rebuild(mode)
            .await
            .map_err(fdo::Error::Failed)?;
        serde_json::to_string(&job).map_err(|err| fdo::Error::Failed(err.to_string()))
    }

    pub async fn rollback(
        &self,
        #[zbus(header)] hdr: Header<'_>,
        generation: u64,
    ) -> fdo::Result<String> {
        check_caller_authorized(
            &self.conn,
            &hdr,
            ACTION_ROLLBACK,
            self.runtime.config.polkit_enabled,
        )
        .await
        .map_err(fdo::Error::AccessDenied)?;

        let job = self
            .runtime
            .start_rollback(generation)
            .await
            .map_err(fdo::Error::Failed)?;
        serde_json::to_string(&job).map_err(|err| fdo::Error::Failed(err.to_string()))
    }

    pub async fn list_generations(&self) -> fdo::Result<String> {
        let gens = generations::list_system_generations(&self.runtime.config.profiles_dir);
        serde_json::to_string(&gens).map_err(|err| fdo::Error::Failed(err.to_string()))
    }

    pub async fn inspect_overrides(&self) -> fdo::Result<String> {
        let ov = overrides::inspect_custom_nix(&self.runtime.config.custom_nix_file);
        serde_json::to_string(&ov).map_err(|err| fdo::Error::Failed(err.to_string()))
    }

    pub async fn check_updates(&self, channel: &str) -> fdo::Result<String> {
        let res = self.runtime.check_updates(channel).await;
        serde_json::to_string(&res).map_err(|err| fdo::Error::Failed(err.to_string()))
    }

    pub async fn upgrade_system(
        &self,
        #[zbus(header)] hdr: Header<'_>,
        channel: &str,
        mode: &str,
    ) -> fdo::Result<String> {
        check_caller_authorized(
            &self.conn,
            &hdr,
            ACTION_MANAGE,
            self.runtime.config.polkit_enabled,
        )
        .await
        .map_err(fdo::Error::AccessDenied)?;

        let job = self
            .runtime
            .start_upgrade(channel, mode)
            .await
            .map_err(fdo::Error::Failed)?;
        serde_json::to_string(&job).map_err(|err| fdo::Error::Failed(err.to_string()))
    }

    #[zbus(signal)]
    pub async fn state_changed(emitter: &SignalEmitter<'_>, state_json: &str) -> zbus::Result<()>;

    #[zbus(signal)]
    pub async fn job_updated(emitter: &SignalEmitter<'_>, job_json: &str) -> zbus::Result<()>;
}
