# Contributing to Nadi OS

Contributions to **Nadi OS** modules, installer (`nadi-setup`), system daemon (`nadi-sysd`), and NixOS VM tests are welcome!

## Engineering & Review Guidelines

1. **Preserve `/etc/nadi/custom.nix` Precedence**: Options mapped from `/etc/nadi/state.json` must use `lib.mkDefault` so user-authored `/etc/nadi/custom.nix` always wins cleanly.
2. **Respect Ownership & License Isolation**:
   - Keep desktop UI / compositor changes in [`NadiOS2027/Veyra`](https://github.com/NadiOS2027/Veyra), not duplicated inside NixOS module workarounds.
   - Never link `veyra-shell` (`GPL-3.0-only`) libraries or sources into MIT `nadi-sysd` or `nadi-setup`.
3. **Offline ISO Closure Integrity**: If adding packages or kernel/hardware toggles to system modules, check [`profiles/nadi-iso.nix`](profiles/nadi-iso.nix) so offline installations remain self-contained.
4. **Verification**:
   - Test flake evaluation with `nix flake check` or targeted `nix build` checks.
   - Follow [`AGENTS.md`](AGENTS.md) and never commit hardcoded developer paths, `.iso`/`.qcow2` images, or `target/`/`build/` directories.
