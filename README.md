# Nadi OS (`NadiOS`)

A NixOS-based Linux desktop distribution (`ID=nadios`, `ID_LIKE=nixos`, `NAME="Nadi OS"`) engineered natively around [**Veyra Desktop**](https://github.com/NadiOS2027/Veyra).

[中文简介](#中文简介) | [Architecture](#architecture) | [Building & Testing](#building--testing) | [Distribution & OTA](#distribution--ota)

---

## Core Architecture

- **Native Veyra Desktop Integration**: Ships `veyra-compositor` (Prism mixed-DPI scaling + Flow tiling), out-of-process `veyra-shell`, `veyra-services`, `xdg-desktop-portal-veyra`, and clean-room native apps (`Files`, `Viewer`, `Capture`, `Music`, `Video`, `Nadi Play`).
- **Dual-Layer Configuration (`nadi-sysd` + `veyra-services`)**:
  - Instant unprivileged desktop changes live in `~/.config/veyra/config.toml` (`~10–50 ms` hot reload).
  - Immutable OS core configuration lives declaratively in `/etc/nadi/state.json` (applied at `lib.mkDefault`), managed by `nadi-sysd` (`org.nadios.System1`) with Polkit authorization and atomic NixOS generation rollback.
  - Hand-authored `/etc/nadi/custom.nix` always takes precedence and is surfaced with override badges in Settings rather than overwritten.
- **Zero-Black-Screen Boot & Greeter**: Unified Plymouth + `Veyra-Greeter` transitions (`session-lock` single-compositor mode and multi-user `greetd-handoff` DRM master transfer).
- **App Ecosystem**: Integrated **Nadi Play** store (`org.nadios.Play`) aggregating **Flatpak** (`Flathub` + [`nadi_flatpak`](https://github.com/NadiOS2027/nadi_flatpak) optimized apps) and **Linyaps** (`如意玲珑`).
- **Cross-Device Continuity**: Built-in **Link to Nadi OS** (`veyra-link` + [`NadiLink-Android`](https://github.com/NadiOS2027/NadiLink-Android)) for mTLS LAN pairing, clipboard push/pull, and file transfers.

---

## Repository Structure

| Path | Description |
|---|---|
| `flake.nix` | Nix Flake exporting `nadi-sysd`, `nadi-setup`, `iso`, `nixosModules.nadi-os`, `nixosConfigurations.{nadi-vm,nadi-desktop,nadi-iso}`, and QEMU `checks` |
| `modules/` | Modular NixOS configuration (`identity`, `desktop-veyra`, `greeter`, `graphics`, `sysd`, `flatpak`, `linyaps`, `portals`, `oobe`, etc.) |
| `nadi-sysd/` | Rust daemon (`org.nadios.System1`) + `nadi-ctl` managing `state.json`, `custom.nix` override scan, `nixos-rebuild`, and generation rollbacks |
| `nadi-setup/` | Clean-room Qt 6 / QML live disk installer (Btrfs + UEFI) and first-boot OOBE wizard |
| `profiles/` | System profiles (`nadi-iso.nix`, `nadi-installed-base.nix`, `nadi-vm-base.nix`, `custom-template.nix`) |
| `brand/` | Official Nadi OS logo (`旋脉 / Pure Wave`) and 8K dark/light wallpapers |
| `tests/` | Automated NixOS QEMU VM test suites (`vm-smoke`, `vm-sysd`, `vm-greeter-handoff`, `vm-m4-matrix`) |
| `scripts/` | GPU VM test runners and validation helpers |

---

## Building & Testing

### Build Components or Live ISO

```bash
# Build system daemon & installer
nix build .#nadi-sysd .#nadi-setup

# Build full bootable Live ISO image (includes offline install closure)
nix build .#iso
```

### Local Co-Development with Sibling `Veyra` Checkout

```bash
nix build --no-write-lock-file --override-input veyra path:../Veyra .#nadi-setup
```

### Run Automated NixOS QEMU VM Checks

```bash
nix flake check
# Individual suites:
nix build .#checks.x86_64-linux.vm-smoke
nix build .#checks.x86_64-linux.vm-sysd
nix build .#checks.x86_64-linux.vm-greeter-handoff
nix build .#checks.x86_64-linux.vm-m4-matrix
```

---

## Distribution & OTA

- **Live ISO Releases**: Published via GitHub Releases with `SHA256SUMS` verification (`release-iso.yml`).
- **Offline-Safe Installs**: `nadi-setup` seeds `/etc/nadi/` and `/var/lib/nadi/sources` from the Live ISO so fresh installs succeed completely offline.
- **Declarative OTA Direction (`NadiOS2027/NadiOS` Flake Channels)**: Systems switch `/etc/nadi/flake.nix` inputs to tracked GitHub release refs (`github:NadiOS2027/NadiOS`) backed by a Nix binary cache + `nadi-sysd` atomic `nixos-rebuild` + generation rollback.
- **Flatpak Curated Repo**: `https://flatpak.nadios.org/nadi.flatpakrepo` (hosted via [`NadiOS2027/nadi_flatpak`](https://github.com/NadiOS2027/nadi_flatpak)).

---

## Licensing

Configuration modules, `nadi-sysd`, `nadi-setup`, scripts, and tests in this repository are licensed under the **MIT License** ([`LICENSE`](LICENSE)). Upstream components consumed via Nix Flakes retain their respective licenses (notably `veyra-shell` under `GPL-3.0-only` as isolated process; see [`Veyra/NOTICE`](https://github.com/NadiOS2027/Veyra/blob/main/NOTICE)).

---

## 中文简介

**Nadi OS** 是基于 **NixOS** 构建、围绕 [**Veyra**](https://github.com/NadiOS2027/Veyra) 原生 Wayland 桌面环境深度定制的 Linux 发行版（`ID=nadios`，`NAME="Nadi OS"`）：

- **双层声明式架构**：高频桌面设置通过 `veyra-services` 热更新（~10–50 ms），系统级核心配置通过 `nadi-sysd` 写入 `/etc/nadi/state.json` 并生成可原子回滚的 NixOS 系统代；手写 `/etc/nadi/custom.nix` 永远优先且不被 GUI 覆写。
- **开箱体验**：内置离线可用的 Qt 6/QML 图形安装器（Btrfs + UEFI）与 OOBE、无黑屏闪烁登录过渡、**Nadi Play** 应用商店（聚合 Flatpak 与如意玲珑），以及 **Link to Nadi OS** 跨端互联。
