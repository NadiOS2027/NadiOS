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

## 4. Dev-Host Testing, Host Sync & Upstream Lock-Sync Workflow

Let `DEV_ROOT="${DEV_ROOT:-$HOME/Developers}"`. Follow these rules every session:

- **Execution & Git:** Run host Nix/Git commands via `flatpak-spawn --host bash -lc '...'`
  when inside a sandboxed agent. Always set `GIT_PAGER=cat` and `GIT_TERMINAL_PROMPT=0`,
  and push via SSH (`git@github.com:NadiOS2027/NadiOS.git`). Always `git add` newly
  created files before running `nix build` or `nix eval` (Nix ignores untracked files
  in Git-tracked Flake repos).
- **Binary Cache:** Authoritative cache is **Cachix** (`https://nadios.cachix.org`,
  key `nadios.cachix.org-1:eCTV3wz0gKzJ8rsEp0Hd6UvzoBgi05co8cG5Hq0xB8o=`). Do not
  use Garnix (`cache.garnix.io`, shut down July 2026).
- **Local Verification Commands:**
  - Core builds + `nadi-sysd` Rust unit tests:
    `nix build -L --no-link --accept-flake-config .#nadi-sysd .#nadi-setup`
    (add `--no-write-lock-file --override-input veyra path:"$DEV_ROOT/Veyra"`
    when testing against unpushed local `Veyra` changes).
  - System evaluation targets:
    `nix eval --no-write-lock-file --accept-flake-config .#nixosConfigurations.nadi-vm.config.system.build.vm.drvPath`
    and `.#nixosConfigurations.nadi-iso.config.system.build.isoImage.drvPath`
    (do not eval `nadi-desktop.config.system.build.toplevel`, which omits disks/bootloader by design).
  - Installer syntax check: `bash -n nadi-setup/scripts/nadi-install-backend.sh`.
- **Host Live System Sync (`/etc/nadi#nadi`):**
  1. Atomically mirror `$DEV_ROOT/Veyra` -> `/var/lib/nadi/sources/veyra` and
     `$DEV_ROOT/NadiOS` -> `/var/lib/nadi/sources/nadi` (`tar` excluding `.git`,
     `target`, `build`, `.dart_tool`, `ephemeral`, `result*`; never overwrite
     `/etc/nadi/{custom.nix,hardware-configuration.nix,filesystems.nix}`).
  2. Refresh local flake lock: `sudo nix flake update veyra nadi --flake /etc/nadi`.
  3. Switch generation: `sudo nixos-rebuild switch --flake /etc/nadi#nadi`.
- **Upstream Lock-Sync & Push Order:**
  1. If `Veyra` also changed, push `Veyra` to `origin/main` first.
  2. Run `nix flake update veyra --accept-flake-config` inside `$DEV_ROOT/NadiOS`
     (confirm zero `path:/home/...` entries in `flake.lock`).
  3. Re-run `nadi-sysd`/`nadi-setup` builds and `nadi-vm`/`nadi-iso` `nix eval`,
     commit, and `git push origin main`.
  4. Never create/push `v*` tags (which trigger `release-iso.yml`) without
     explicit user authorization.
