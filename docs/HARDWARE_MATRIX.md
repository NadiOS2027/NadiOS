# Nadi OS — Hardware & Integration Validation Matrix (M4)

> Baseline date: `2026-12-05`. Every item below is explicitly labeled as **Verified fact** (reproduced in this session or recorded from an observed run) or **Pending bare-metal run** (design target requiring physical Nadi OS boot). No bare-metal results are fabricated or extrapolated.

---

## 1. Verified Facts — Automated QEMU/KVM DRM/KMS (`virtio-vga`)

| Check / Target | Scope | Measured Outcome | Store Evidence |
| --- | --- | --- | --- |
| `checks.x86_64-linux.vm-greeter-handoff` | Multi-user `Veyra-Greeter` Path 2 (`greetd-handoff`, users `nadi` UID 1000 & `alice` UID 1001): wrong-password PAM rejection, valid PAM login (`nadi\n`), card dissolve -> `prepare_handoff` IPC -> `greetd` `start_session`, detached `veyra-compositor --greeter` (`drmDropMaster` + scanout FB retention across `session-1` close to `session-3`), receiver atomic CRTC swap -> `HANDOFF_DONE`, unblur entrance | **PASSED** (`17.18s`): `outcome="handoff_done"`, `hold_ms=2221`, `incoming_first_flip_ms=1775`, `total_handoff_ms=2221`, `locked=false`, `greeter_mode=false`, `org.veyra.Services1` active, `0` Quickshell crashes, `0` core dumps; visually verified `greeter-handoff-login.png` & `greeter-handoff-desktop.png` | `/nix/store/94rzp949n8drxdimmkcrq61p01qjg7px-vm-test-run-nadi-vm-greeter-handoff` |
| `checks.x86_64-linux.vm-m4-matrix` | Dual-output DRM (`virtio-vga,max_outputs=2`, `Virtual-1` `1280×800` + `Virtual-2` `5120×2160`): concurrent mixed-DPI Prism (`Virtual-1` `1.5x Supersample(3)` + `Virtual-2` `2.0x NativeInteger` `0 MiB` offscreen) & `cycle_output`; first-party apps (`veyra-files`, `veyra-viewer`, `veyra-capture`, `veyra-files --chooser`) + bare Nadi OS titles; PipeWire + WirePlumber + `veyra-screencast-helper`; `grim` + lock-screen fail-closed; `fcitx5` + `text-input-v3` env; DPMS toggle | **PASSED** (`35.17s`): `2` DRM outputs verified; mapped titles `['文件 — /home/nadi', '图像查看器', '截图与取色']` (`0` `Veyra ` prefixes) + `--chooser`; `veyra-screencast-helper --check-caps` `{"pipewire_version":"1.6.11","status":"ok"}`; live PipeWire stream `{"node_id":52,"width":1280,"height":800,"source_type":1}` visible in `pw-cli ls Node`; `grim` succeeded unlocked and failed closed when locked; `fcitx5-remote` & `QT_IM_MODULES=wayland` (`GTK_IM_MODULE`/`QT_IM_MODULE` unset); `set_dpms` `false->true` clean; `0` crashes, `0` core dumps; visually verified `m4-dual-output-apps.png` | `/nix/store/5al8z3zn4412gkpyi087nqgflc0j750x-vm-test-run-nadi-vm-m4-matrix` |
| `scripts/run-vm-gpu.sh --gpu igpu` | Interactive QEMU 11 + VirGL 3D GPU VM backed by host Intel Arrow Lake-S (`/dev/dri/renderD128`) | **Verified (`2026-12-04`)**: User confirmed smooth GPU-accelerated interactive Veyra Desktop + Settings convergence (`1600×900` SDL/VirGL) | [`scripts/run-vm-gpu.sh`](../scripts/run-vm-gpu.sh) |

---

## 2. Verified Facts — Named Physical GPUs (Arch Linux Host, Controlled Surfaceless GLES Benchmark)

Executed after M4 Step 1 edits (`cargo run --release --offline --example prism_benchmark -- --render-node <node> --frames 60 --warmup 10` in `veyra-compositor`; `GL Err = 0` on all scenarios).  
*Limits:* Surfaceless EGL/GLES benchmark excludes KMS presentation latency, panel scanout, board power draw, and theoretical memory-bandwidth utilization extrapolation (`PLAN.md` §6).

### 2.1 Intel Arrow Lake-S (`/dev/dri/renderD128` — `Mesa Intel(R) Graphics (ARL)`, `OpenGL ES 3.2 Mesa 26.3.1-arch1.3`)

| Scenario | Frames | Physical | Render Target | Area Ratio | Offscreen MiB | Damage | CPU r/res p50 (µs) | GPU Render avg/p50/p95/p99 (µs) | GPU Resolve avg/p50/p95/p99 (µs) | GL Err |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `5K_200_native_integer_full` | 60 | `5120×2880` | `5120×2880` | `1.00×` | `0.0` | Full | `179/0` | `2386/2253/2830/3207` | `0/0/0/0` | `0` |
| `4K_150_native_fractional_full` | 60 | `3840×2160` | `3840×2160` | `1.00×` | `0.0` | Full | `94/0` | `1268/1217/1640/1661` | `0/0/0/0` | `0` |
| `4K_150_supersample_r3_full` | 60 | `3840×2160` | `7680×4320` | `4.00×` | `126.6` | Full | `162/56` | `5393/5284/5971/6452` | `1532/1488/1709/1834` | `0` |
| `4K_150_supersample_r3_partial` | 60 | `3840×2160` | `7680×4320` | `4.00×` | `126.6` | Partial | `224/41` | `1117/1093/1460/1514` | `1485/1475/1556/1578` | `0` |
| `mixed_dpi_5k_native_plus_4k_r3_concurrent` | 60 | `5120×2880` | `7680×4320` | `4.00×` | `126.6` | Full | `220/50` | `7464/7474/7596/7700` | `1481/1474/1504/1566` | `0` |

### 2.2 NVIDIA GeForce RTX 5060 Ti (`/dev/dri/renderD129` — `NVIDIA GeForce RTX 5060 Ti/PCIe/SSE2`, `OpenGL ES 3.2 NVIDIA 620.73.04`)

| Scenario | Frames | Physical | Render Target | Area Ratio | Offscreen MiB | Damage | CPU r/res p50 (µs) | GPU Render avg/p50/p95/p99 (µs) | GPU Resolve avg/p50/p95/p99 (µs) | GL Err |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `5K_200_native_integer_full` | 60 | `5120×2880` | `5120×2880` | `1.00×` | `0.0` | Full | `40/0` | `342/342/346/346` | `0/0/0/0` | `0` |
| `4K_150_native_fractional_full` | 60 | `3840×2160` | `3840×2160` | `1.00×` | `0.0` | Full | `38/0` | `234/193/198/2629` | `0/0/0/0` | `0` |
| `4K_150_supersample_r3_full` | 60 | `3840×2160` | `7680×4320` | `4.00×` | `126.6` | Full | `39/17` | `808/811/817/818` | `178/155/159/1505` | `0` |
| `4K_150_supersample_r3_partial` | 60 | `3840×2160` | `7680×4320` | `4.00×` | `126.6` | Partial | `36/16` | `221/177/237/2542` | `155/155/159/161` | `0` |
| `mixed_dpi_5k_native_plus_4k_r3_concurrent` | 60 | `5120×2880` | `7680×4320` | `4.00×` | `126.6` | Full | `76/18` | `1229/1158/1521/3362` | `156/156/159/159` | `0` |

### 2.3 Prior Physical TTY Standalone DRM/KMS Run (Arch Linux Host, Veyra Phase 3)

- **GPU / Display:** NVIDIA GeForce RTX 5060 Ti (`620.73.04`, `/dev/dri/card2` + `/dev/dri/renderD129`), `HDMI-A-3` `3840×2160 @ 60.00 Hz`, `--scale 1.5 --prism-mode auto` (`7680×4320 -> 3840×2160` `R=3`, `126 MiB`), `atomic_modesetting=true`.
- **Measured Outcome (`2437` frames):** `vblank_p50_us=16686`, `hw_cursor_frames=1543`, `sw_cursor_frames=0`, `cursor_only_frames=817`, `3` clean `Ctrl+Alt+F1` VT switch cycles (`Veyra/PLAN.md` §2).

---

## 3. Pending Bare-Metal Nadi OS Runs (Unverified on Physical Hardware Until Booted)

The following items require booting a bare-metal Nadi OS installation (e.g. via M5 Live ISO -> target disk) on physical GPUs and monitors; nested QEMU/KVM and surfaceless host EGL runs do not prove standalone bare-metal DRM/KMS driver behavior:

| Target Profile | Verification Items | How to Record |
| --- | --- | --- |
| **NVIDIA GeForce RTX 5060 Ti (`nadi.hardware.nvidia.enable = true; open = true;`) on 4K panel** | Bare-metal `Veyra-Greeter` Path 2 `greetd-handoff` KMS timings (`hold_ms`, `incoming_first_flip_ms`), hardware cursor plane scanout, real-world OBS/Chromium WebRTC PipeWire `ScreenCast` capture, live `fcitx5` CJK typing, S3/S0ix suspend/resume, board power draw | Run `nadi-hw-validate >> HARDWARE_MATRIX.md` inside live bare-metal Nadi OS session |
| **Intel Arrow Lake-S iGPU (bare-metal `i915`/`xe` KMS)** | Standalone Nadi OS boot (`greeter-handoff`), multi-monitor hotplug + spanning-surface scaling across physical HDMI/DP outputs, `--disable-hw-cursor` fallback parity | Run `nadi-hw-validate` |
| **AMD Radeon (RDNA / `amdgpu` KMS)** | Standalone Nadi OS boot, VRR/VBlank stability, PipeWire `ScreenCast` + `veyra-files`/`viewer`/`capture` hardware render | Run `nadi-hw-validate` |
