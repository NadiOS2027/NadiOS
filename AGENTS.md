# Nadi OS — Agent Working Rules

> Applies to work under the `NadiOS` repository. Initial baseline: 2026-12-04.
> Upstream desktop dependency: `github:NadiOS2027/Veyra` (`veyra` Flake input).

## 1. Evidence & Truthfulness Rules

1. Inspect actual files and build/test output before stating facts.
2. Distinguish **verified fact**, **design target**, and **unverified hypothesis** in every plan, ADR, and report.
3. Never claim a Nix build, `nixosTest` QEMU VM boot, ISO boot, or hardware DRM test passed unless executed and observed after the final edit.

## 2. Official Distribution Identity & Boundaries

- **Identity (`/etc/os-release`):** Strictly `ID=nadios`, `ID_LIKE=nixos`, `NAME="Nadi OS"` (always includes the space).
- **Desktop / OS Separation:**
  - Desktop session state (`~/.config/veyra/config.toml` overlaid on `/etc/veyra/defaults.toml`) belongs to `veyra-services` (`org.veyra.Services1`), **never** to `nixos-rebuild`.
  - Immutable OS configuration belongs to `nadi-sysd` (`org.nadios.System1`) writing structured `/etc/nadi/state.json` via Polkit validation.
  - **Never** parse or rewrite user-authored `/etc/nadi/custom.nix` via regex or GUI automation.
  - **GPL-3.0 Isolation:** `veyra-shell` stays strictly out-of-process. Do not link `nadi-sysd`, greeter, installer, or OS daemons against GPL-3.0 `veyra-shell` code.

## 3. Greeter & Display Continuity Boundary

- Boot -> Greeter -> Desktop transitions must preserve active DRM scanout without `drm_fb_release` black frames (either via Path 1 single-compositor `session-lock` or Path 2 `greetd-handoff` overlapping DRM master transfer).
- Never claim `0 ms` hardware transition on a specific GPU/connector without named-hardware validation.
