# Nadi OS — Architectural Decision Records

## M-ADR-001 — Separate Distribution Repository & GPL-3.0 Isolation (2026-12-04)

- **Decision status:** Accepted design direction.
- **Decision:** Keep Nadi OS NixOS modules, `nadi-sysd`, VM tests, and installer in `NadiOS`, referencing `github:NadiOS2027/Veyra` via Flake input while preserving GPL-3.0 process isolation for `veyra-shell`.
- **Rationale:** Keeps upstream Veyra distro-agnostic (Arch + NixOS) while allowing atomic Flake lockfile updates for Nadi OS.

## M-ADR-002 — Dual-Layer State (`defaults.toml` + `config.toml` / `state.json` + `custom.nix`) (2026-12-04)

- **Decision status:** Accepted design direction.
- **Decision:** Route desktop preferences via `veyra-services`, mutable host settings (`timedated`, NM, BlueZ) directly to systemd/desktop daemons, and immutable OS core settings via `nadi-sysd` -> structured `/etc/nadi/state.json` (`lib.mkDefault`), leaving `/etc/nadi/custom.nix` untouched and higher-precedence.
- **Rationale:** Eliminates rebuild stalls for everyday settings while keeping OS updates/rollbacks 100% atomic and compatible with hand-written Nix.

## M-ADR-003 — Zero-Black-Screen `Veyra-Greeter` Continuity (`session-lock` + `greetd-handoff`) (2026-12-04)

- **Decision status:** Accepted design direction (Path 1 & Path 2 verified in QEMU/KVM DRM/KMS `2026-12-05`; bare-metal physical GPU DRM runs tracked in [docs/HARDWARE_MATRIX.md](docs/HARDWARE_MATRIX.md)).
- **Decision:** Default single-user installations to `session-lock` (single compositor with fail-closed `ext-session-lock-v1` before desktop mapping) and implement `greetd-handoff` (overlapping `drmDropMaster` retaining scanout FB until user compositor commits blurred entrance frame) for multi-user logins, paired with a unified frosted-blur unblur/zoom/spring choreography.
- **Rationale:** Prevents kernel `drm_fb_release` CRTC blanking between login and desktop reveal.

## M-ADR-004 — NixOS Declarative Core + Flatpak Default Desktop App Ecosystem (2026-12-04)

- **Decision status:** Accepted design direction.
- **Decision:** Ship OS core, Veyra desktop, and first-party utilities via NixOS derivations, enable Flatpak (`Flathub`) out of the box backed by `xdg-desktop-portal-veyra` as the default user GUI app layer, and keep `custom.nix` / `state.json` available for declarative CLI/system packages.
- **Rationale:** Gives non-Nix users safe sandboxed app installation with native Veyra File Chooser, Portal screenshot/screencast, and dark/light sync without triggering full OS rebuilds per GUI app.
