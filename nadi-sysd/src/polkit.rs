//! Polkit (`org.freedesktop.PolicyKit1.Authority`) authorization helper for `nadi-sysd`.

use std::collections::HashMap;

use zbus::{
    Connection,
    message::Header,
    zvariant::Value,
};

pub const ACTION_MANAGE: &str = "org.nadios.system.manage";
pub const ACTION_ROLLBACK: &str = "org.nadios.system.rollback";

/// Verify the D-Bus caller is either UID 0 or authorized by Polkit for `action_id`.
pub async fn check_caller_authorized(
    conn: &Connection,
    header: &Header<'_>,
    action_id: &str,
    polkit_enabled: bool,
) -> Result<(), String> {
    if !polkit_enabled {
        return Ok(());
    }

    let sender = header
        .sender()
        .map(|s| s.as_str().to_string())
        .ok_or_else(|| "missing D-Bus caller sender header".to_string())?;

    let dbus_proxy = zbus::Proxy::new(
        conn,
        "org.freedesktop.DBus",
        "/org/freedesktop/DBus",
        "org.freedesktop.DBus",
    )
    .await
    .map_err(|err| format!("failed creating D-Bus daemon proxy: {err}"))?;

    let uid: u32 = dbus_proxy
        .call("GetConnectionUnixUser", &(sender.as_str(),))
        .await
        .map_err(|err| format!("failed resolving caller UID: {err}"))?;

    if uid == 0 {
        return Ok(());
    }

    let polkit_proxy = zbus::Proxy::new(
        conn,
        "org.freedesktop.PolicyKit1",
        "/org/freedesktop/PolicyKit1/Authority",
        "org.freedesktop.PolicyKit1.Authority",
    )
    .await
    .map_err(|err| format!("failed connecting to PolicyKit1 Authority: {err}"))?;

    let mut subject_details: HashMap<&str, Value<'_>> = HashMap::new();
    subject_details.insert("name", Value::from(sender.as_str()));
    let subject = ("system-bus-name", subject_details);
    let details: HashMap<&str, &str> = HashMap::new();
    // Flag 0x1 = AllowUserInteraction
    let flags: u32 = 1;
    let cancellation_id = "";

    let (is_authorized, _is_challenge, _details): (bool, bool, HashMap<String, String>) =
        polkit_proxy
            .call(
                "CheckAuthorization",
                &(subject, action_id, details, flags, cancellation_id),
            )
            .await
            .map_err(|err| format!("Polkit authorization check failed for {action_id}: {err}"))?;

    if !is_authorized {
        return Err(format!(
            "Polkit denied action '{action_id}' for caller '{sender}' (uid {uid})"
        ));
    }

    Ok(())
}
