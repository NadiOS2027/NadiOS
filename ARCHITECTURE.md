# Nadi OS — System Architecture

> **Status:** M0–M4 verified (`2026-12-05`: Path 1 & Path 2 `Veyra-Greeter` + `nadi-sysd` + QEMU dual-output/ScreenCast/app matrix verified); bare-metal Nadi OS hardware boot (tracked alongside [docs/HARDWARE_MATRIX.md](docs/HARDWARE_MATRIX.md)) and M5 Live ISO remain design targets.

## 1. Dual-Layer Configuration Model

Nadi OS cleanly separates high-frequency desktop state from immutable OS state:

1. **Path A — Desktop User Preferences (`~/.config/veyra/config.toml`):** Owned by `veyra-services` (`org.veyra.Services1`), layered over read-only `/etc/veyra/defaults.toml`. Applies in ~10–50 ms with zero root prompts and zero `nixos-rebuild`.
2. **Path B — Mutable OS Runtime Daemons:** Host timezone (`time.timeZone = lib.mkDefault null` -> `systemd-timedated`), Wi-Fi/VPN (`NetworkManager`), Bluetooth (`BlueZ`), and power profiles (`power-profiles-daemon`) apply immediately and persist outside immutable `/nix/store`.
3. **Path C — Immutable OS Core (`/etc/nadi/state.json` + `/etc/nadi/custom.nix`):** Managed by non-GPL Rust daemon `nadi-sysd` (`org.nadios.System1`) and `nadi-ctl` behind Polkit (`org.nadios.system.{manage,rollback}`). `managed-state.nix` applies `/etc/nadi/state.json` at `lib.mkOverride 900` so managed GUI settings take precedence over distribution `lib.mkDefault` (1000) defaults while yielding cleanly to explicit user-authored overrides (100) in `/etc/nadi/custom.nix`. Nexus (`NadiPage.qml` via `NadiSystem`) and `nadi-ctl` reject patches touching overridden keys, validate schema before atomic write, invoke `nixos-rebuild` asynchronously (`switch` or `boot`), restore `state.json` on failure, and support 1-click generation rollbacks.

## 2. Zero-Black-Screen `Veyra-Greeter` Continuity

- **Path 1 (`nadi.greeter.mode = "session-lock"` — default for single-user desktops):** `greetd` starts `veyra-compositor --start-locked` + `veyra-session`; compositor enforces `ext-session-lock-v1` before any desktop surface maps. PAM unlock finishes inside the identical compositor and DRM CRTC -> `0 ms` black frames.
- **Path 2 (`nadi.greeter.mode = "greetd-handoff"` — multi-user workstations):** `veyra-greeter-launcher` starts `veyra-compositor --greeter --handoff-socket /run/veyra-greeter/handoff.sock --handoff-ready-fd <fd> --handoff-timeout-ms 3500` spawning clean-room `veyra-greeter` (non-GPL Qt 6/QML on `Veyra.UI`). After PAM login, `veyra-greeter` dissolves its card into pure frosted wallpaper (`blur=1.0, scale=1.04`), sends `start_session` to `greetd` + `prepare_handoff` to compositor IPC, and exits; the greeter compositor drops `libinput` / `libseat` (`drmDropMaster` + `DrmOutputManager::pause()`) while retaining `drm_fd` and active scanout FBs across `systemd-logind` session switch (`HANDOFF_READY`), holds up to `--handoff-timeout-ms`, receives `HANDOFF_DONE` on the user compositor's first atomic VBlank flip (`veyra-compositor --handoff-socket ...` deferring its initial flip until `Background.qml` commits), and exits `0` while `Background.qml` runs the unblur (`1.0 -> 0.0`) + zoom (`1.04 -> 1.00`) reveal animation.

## 3. NixOS Module Layout (`modules/`)

- `identity.nix`: Official `/etc/os-release` (`ID=nadios`, `ID_LIKE=nixos`, `NAME="Nadi OS"`).
- `managed-state.nix`: Pure reader for structured `nadi.managedState` / `state.json` defaults (`lib.mkOverride 900`, overriding distribution `lib.mkDefault` while yielding to `custom.nix`).
- `sysd.nix`: Enables `nadi-sysd` (`org.nadios.System1`) systemd D-Bus service, `nadi-ctl`, D-Bus system policy, and Polkit actions/rules.
- `desktop-veyra.nix`: Enables `veyra.nixosModules.veyra` + `/etc/veyra/defaults.toml` + `nadi.xwayland.enable` + `udisks2`/`gvfs`/`upower`/`power-profiles-daemon`/`polkit`/`veyra-lock` PAM.
- `greeter.nix`: Plymouth smooth splash + `greetd` configuration for `session-lock` vs `greetd-handoff`.
- `graphics.nix`: `hardware.graphics` + optional NVIDIA open-kernel KMS stack.
- `audio-pipewire.nix`: `PipeWire` + `WirePlumber` + ALSA/Pulse compatibility + `rtkit`.
- `i18n-ime.nix`: Native Wayland `fcitx5` (`fcitx5-chinese-addons`, `fcitx5-rime`) + CJK/Emoji/Nerd/Material fonts + `time.timeZone = lib.mkDefault null`.
- `portals.nix`: System-wide `xdg-desktop-portal-veyra` routing (`Veyra` desktop -> `["veyra" "gtk"]`).
- `flatpak.nix`: `services.flatpak.enable = true` default graphical application ecosystem.
