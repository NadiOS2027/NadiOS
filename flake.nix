{
  description = "Nadi OS — NixOS distribution built natively around Veyra Desktop";

  # Verified 2026-12-05 (M4): flake locked; M2 (Veyra-Greeter Path 1), M3 (nadi-sysd
  # + Nexus NadiPage + offline rebuild/rollback), and M4 (Veyra-Greeter Path 2
  # multi-user greetd-handoff + dual-output Prism + first-party apps + PipeWire
  # ScreenCast + fcitx5 + DPMS) verified via `checks.x86_64-linux.{vm-smoke,vm-sysd,
  # vm-greeter-handoff,vm-m4-matrix}`; `nixosConfigurations.nadi-vm.config.system.build.vm`
  # builds cleanly (`/nix/store/f8d4yc2l316bz481imrwkpwi7g0a2ikv-nixos-vm`).

  nixConfig = {
    extra-substituters = [ "https://cache.garnix.io" ];
    extra-trusted-public-keys = [ "cache.garnix.io:CTFPyKSLcx5RMJKfLo5EEPUObbA78b0YQ2DTCJXqr9g=" ];
  };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    veyra = {
      url = "github:NadiOS2027/Veyra";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, veyra }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      formatNixDate = d: "${builtins.substring 0 4 d}.${builtins.substring 4 2 d}.${builtins.substring 6 2 d}";
      rawSelfDate = self.lastModifiedDate or "19700101000000";
      hasRealSelfDate = builtins.substring 0 4 rawSelfDate != "1970";
      buildDateFile = ./BUILD_DATE;
      fileBuildDate =
        if builtins.pathExists buildDateFile
        then nixpkgs.lib.trim (builtins.readFile buildDateFile)
        else "";
      rawFallbackDate = nixpkgs.lastModifiedDate or "20261209000000";
      nadiBuildDate =
        if hasRealSelfDate then formatNixDate rawSelfDate
        else if fileBuildDate != "" then fileBuildDate
        else formatNixDate rawFallbackDate;
      cleanSrc = dir:
        nixpkgs.lib.cleanSourceWith {
          src = dir;
          filter = path: type:
            let
              base = baseNameOf (toString path);
            in
            !(type == "directory" && builtins.elem base [ "target" "build" ".git" ".dart_tool" "ephemeral" ])
            && !(nixpkgs.lib.hasPrefix "result" base);
        };
      nadi-sysd = pkgs.rustPlatform.buildRustPackage {
        pname = "nadi-sysd";
        version = "0.1.0";
        src = cleanSrc ./nadi-sysd;
        cargoLock.lockFile = ./nadi-sysd/Cargo.lock;
        meta.mainProgram = "nadi-ctl";
      };
      nadi-setup = pkgs.stdenv.mkDerivation {
        pname = "nadi-setup";
        version = "0.1.0";
        src = cleanSrc ./nadi-setup;
        nativeBuildInputs = [
          pkgs.cmake
          pkgs.ninja
          pkgs.makeWrapper
          pkgs.qt6.wrapQtAppsHook
        ];
        buildInputs = [
          pkgs.qt6.qtbase
          pkgs.qt6.qtdeclarative
          pkgs.qt6.qtwayland
          pkgs.python3
        ];
        qtWrapperArgs = [
          "--prefix QML_IMPORT_PATH : ${veyra.packages.${system}.veyra-ui}/lib/qt6/qml"
          "--set VEYRA_GREETER_WALLPAPER ${./brand/wallpapers/nadi-os-wallpaper-dark-8k.png}"
          "--prefix PATH : /run/wrappers/bin:${pkgs.lib.makeBinPath [
            pkgs.parted
            pkgs.btrfs-progs
            pkgs.dosfstools
            pkgs.efibootmgr
            pkgs.pciutils
            pkgs.util-linux
            pkgs.coreutils
            pkgs.gnugrep
            pkgs.gawk
            pkgs.systemd
            pkgs.udev
            pkgs.nixos-install-tools
            pkgs.nix
            pkgs.nixos-rebuild
            pkgs.shadow
            pkgs.networkmanager
          ]}"
        ];
        postInstall = ''
          wrapProgram $out/bin/nadi-install-backend \
            --prefix PATH : ${pkgs.lib.makeBinPath [
              pkgs.parted
              pkgs.btrfs-progs
              pkgs.dosfstools
              pkgs.efibootmgr
              pkgs.pciutils
              pkgs.util-linux
              pkgs.coreutils
              pkgs.gnugrep
              pkgs.gawk
              pkgs.systemd
              pkgs.udev
              pkgs.nixos-install-tools
              pkgs.nix
            ]} \
            --suffix PATH : /run/wrappers/bin:/run/current-system/sw/bin
          wrapProgram $out/bin/nadi-oobe-apply \
            --prefix PATH : ${pkgs.lib.makeBinPath [
              pkgs.coreutils
              pkgs.systemd
              pkgs.shadow
              pkgs.nixos-rebuild
              pkgs.nix
            ]} \
            --suffix PATH : /run/wrappers/bin:/run/current-system/sw/bin
        '';
        meta = {
          description = "Clean-room Qt6/QML Installer and First-Boot OOBE for Nadi OS";
          platforms = pkgs.lib.platforms.linux;
        };
      };
    in
    {
      packages.${system} = {
        inherit nadi-sysd nadi-setup;
        iso = self.nixosConfigurations.nadi-iso.config.system.build.isoImage;
        default = nadi-sysd;
      };

      nixosModules.nadi-os = import ./modules {
        inherit veyra nadiBuildDate;
        nadiSysd = nadi-sysd;
        nadiSetup = nadi-setup;
      };
      nixosModules.default = self.nixosModules.nadi-os;

      nixosConfigurations = {
        # Reproducible QEMU test & development VM target (M1/M2, live sysd rebuilds)
        nadi-vm = nixpkgs.lib.nixosSystem {
          inherit system;
          modules = [
            self.nixosModules.nadi-os
            ./profiles/nadi-vm-base.nix
            ({ config, lib, pkgs, ... }:
              let
                seedBaseNix = ./profiles/nadi-vm-base.nix;
                seedCustomNix = ./profiles/custom-template.nix;
                seedStateJson = pkgs.writeText "state.json" (builtins.toJSON {
                  schema_version = 1;
                  hostName = "nadi-vm";
                  locale = "zh_CN.UTF-8";
                  nvidiaEnable = false;
                  nvidiaOpen = true;
                  flatpakEnable = true;
                  xwaylandEnable = false;
                  greeterMode = "session-lock";
                  extraPackages = [ ];
                });
                xwaylandVariant = nixpkgs.lib.nixosSystem {
                  inherit system;
                  modules = [
                    "${nixpkgs}/nixos/modules/virtualisation/qemu-vm.nix"
                    self.nixosModules.nadi-os
                    ./profiles/nadi-vm-base.nix
                    {
                      virtualisation.writableStore = true;
                      virtualisation.writableStoreUseTmpfs = false;
                      nadi.buildDate = nadiBuildDate;
                      nadi.managedState = {
                        schema_version = 1;
                        hostName = "nadi-vm";
                        locale = "zh_CN.UTF-8";
                        nvidiaEnable = false;
                        nvidiaOpen = true;
                        flatpakEnable = true;
                        xwaylandEnable = true;
                        greeterMode = "greetd-handoff";
                        extraPackages = [ ];
                      };
                    }
                  ];
                };
                allSystemPkgOutputs =
                  let
                    togglePkgs = [
                      pkgs.xwayland
                      pkgs.flatpak
                      pkgs.greetd
                    ];
                    allPkgs = config.environment.systemPackages ++ xwaylandVariant.config.environment.systemPackages ++ togglePkgs;
                    outputsFor = p:
                      let
                        want = lib.unique ((p.meta.outputsToInstall or [ (p.outputName or "out") ]) ++ config.environment.extraOutputsToInstall);
                      in
                      [ p ] ++ builtins.concatMap (o: lib.optional (p ? ${o}) p.${o}) want;
                  in
                  builtins.concatMap outputsFor allPkgs;
                seedFlakeNix = pkgs.writeText "nadi-vm-flake.nix" ''
                  {
                    nixConfig = {
    extra-substituters = [ "https://cache.garnix.io" ];
    extra-trusted-public-keys = [ "cache.garnix.io:CTFPyKSLcx5RMJKfLo5EEPUObbA78b0YQ2DTCJXqr9g=" ];
  };

  inputs = {
                      nixpkgs.url = "path:${nixpkgs}";
                      m3shapes = {
                        url = "path:${veyra.inputs.m3shapes}";
                        inputs.nixpkgs.follows = "nixpkgs";
                      };
                      veyra = {
                        url = "path:${veyra}";
                        inputs.nixpkgs.follows = "nixpkgs";
                        inputs.m3shapes.follows = "m3shapes";
                      };
                      nadi = {
                        url = "path:${self}";
                        inputs.nixpkgs.follows = "nixpkgs";
                        inputs.veyra.follows = "veyra";
                      };
                    };

                    outputs = { nixpkgs, nadi, ... }: {
                      nixosConfigurations.nadi-vm = nixpkgs.lib.nixosSystem {
                        system = "x86_64-linux";
                        modules = [
                          "${nixpkgs}/nixos/modules/virtualisation/qemu-vm.nix"
                          nadi.nixosModules.nadi-os
                          ./vm-base.nix
                          ./custom.nix
                          {
                            virtualisation.writableStore = true;
                            virtualisation.writableStoreUseTmpfs = false;
                            nadi.managedStateFile = ./state.json;
                            nadi.buildDate = "${nadiBuildDate}";
                          }
                        ];
                      };
                    };
                  }
                '';
              in
              {
                virtualisation.vmVariant.virtualisation = {
                  writableStore = true;
                  writableStoreUseTmpfs = false;
                  diskSize = 8192;
                  memorySize = 4096;
                  cores = 4;
                  graphics = true;
                  qemu.options = [
                    "-vga none"
                    "-device virtio-vga"
                  ];
                };

                system.extraDependencies = [
                  nixpkgs
                  veyra
                  veyra.inputs.m3shapes
                  self
                  xwaylandVariant.config.system.build.toplevel
                  pkgs.xwayland
                  pkgs.mkfontscale
                  pkgs.flatpak
                  pkgs.greetd
                  pkgs.stdenv
                  pkgs.stdenvNoCC
                  pkgs.bashInteractive
                  pkgs.coreutils
                  pkgs.diffutils
                  pkgs.perl
                  pkgs.jq
                  pkgs.python3
                  pkgs.lndir
                  pkgs.desktop-file-utils
                  pkgs.shared-mime-info
                  pkgs.texinfo
                  pkgs.dbus
                  pkgs.libxslt
                  pkgs.libxslt.bin
                  pkgs.docbook-xsl-nons
                  pkgs.makeShellWrapper
                  pkgs.dieHook
                  pkgs.gnused
                ] ++ allSystemPkgOutputs ++ config.system.checks;

                systemd.services.nadi-vm-heal-nix-db = {
                  description = "Prune missing store paths from Nix SQLite DB on persistent nadi-vm disks";
                  unitConfig.DefaultDependencies = false;
                  wantedBy = [ "sysinit.target" ];
                  after = [ "local-fs.target" ];
                  before = [
                    "register-nix-paths.service"
                    "nix-daemon.socket"
                    "nix-daemon.service"
                    "sysinit.target"
                  ];
                  conflicts = [ "shutdown.target" ];
                  serviceConfig = {
                    Type = "oneshot";
                    RemainAfterExit = true;
                  };
                  script = ''
                    exec ${pkgs.python3}/bin/python3 - <<'PY'
                    import os
                    import sqlite3
                    import sys

                    db_path = "/nix/var/nix/db/db.sqlite"
                    if not os.path.exists(db_path):
                        sys.exit(0)

                    conn = sqlite3.connect(db_path, timeout=30)
                    try:
                        missing = [
                            (row[0], row[1])
                            for row in conn.execute("SELECT id, path FROM ValidPaths")
                            if not os.path.lexists(row[1])
                        ]
                        if not missing:
                            sys.exit(0)

                        missing_ids = [row[0] for row in missing]
                        missing_paths = [row[1] for row in missing]
                        conn.execute("PRAGMA foreign_keys = OFF")
                        conn.execute("BEGIN")
                        chunk = 500
                        for i in range(0, len(missing_ids), chunk):
                            ids = missing_ids[i : i + chunk]
                            paths = missing_paths[i : i + chunk]
                            ph_ids = ",".join("?" for _ in ids)
                            ph_paths = ",".join("?" for _ in paths)
                            conn.execute(
                                f"DELETE FROM Refs WHERE referrer IN ({ph_ids}) OR reference IN ({ph_ids})",
                                ids + ids,
                            )
                            conn.execute(
                                f"DELETE FROM DerivationOutputs WHERE drv IN ({ph_ids}) OR path IN ({ph_paths})",
                                ids + paths,
                            )
                            conn.execute(
                                f"DELETE FROM ValidPaths WHERE id IN ({ph_ids})",
                                ids,
                            )
                        conn.commit()
                        fk_errs = conn.execute("PRAGMA foreign_key_check").fetchall()
                        if fk_errs:
                            raise RuntimeError(f"foreign_key_check non-empty after prune: {fk_errs[:5]}")
                        print(f"nadi-vm-heal-nix-db: pruned {len(missing)} stale ValidPaths entries")
                    finally:
                        conn.close()
                    PY
                  '';
                };

                systemd.services.nadi-vm-seed-flake = {
                  description = "Seed /etc/nadi declarative flake and baseline system generation for nadi-vm";
                  wantedBy = [ "multi-user.target" ];
                  after = [ "local-fs.target" "nadi-vm-heal-nix-db.service" ];
                  wants = [ "nix-daemon.socket" ];
                  before = [ "nadi-sysd.service" ];
                  path = [ pkgs.nix pkgs.coreutils pkgs.diffutils ];
                  serviceConfig = {
                    Type = "oneshot";
                    RemainAfterExit = true;
                  };
                  script = ''
                    mkdir -p /etc/nadi /nix/var/nix/profiles
                    if [ ! -e /etc/nadi/vm-base.nix ] || ! cmp -s "${seedBaseNix}" /etc/nadi/vm-base.nix; then
                      cp "${seedBaseNix}" /etc/nadi/vm-base.nix
                      chmod 0644 /etc/nadi/vm-base.nix
                    fi
                    flake_updated=0
                    if [ ! -e /etc/nadi/flake.nix ] || ! cmp -s "${seedFlakeNix}" /etc/nadi/flake.nix; then
                      cp "${seedFlakeNix}" /etc/nadi/flake.nix
                      chmod 0644 /etc/nadi/flake.nix
                      flake_updated=1
                    fi
                    if [ ! -e /etc/nadi/custom.nix ]; then
                      cp "${seedCustomNix}" /etc/nadi/custom.nix
                      chmod 0644 /etc/nadi/custom.nix
                    fi
                    if [ ! -e /etc/nadi/state.json ]; then
                      cp "${seedStateJson}" /etc/nadi/state.json
                      chmod 0644 /etc/nadi/state.json
                    fi
                    if [ "$flake_updated" = "1" ] || [ ! -e /etc/nadi/flake.lock ]; then
                      rm -f /etc/nadi/flake.lock
                      nix flake lock --offline /etc/nadi
                    fi
                    for p in /nix/var/nix/profiles/system-*-link; do
                      if [ -L "$p" ] && [ ! -e "$p" ]; then
                        rm -f "$p"
                      fi
                    done
                    if [ ! -e /nix/var/nix/profiles/system ] && [ -e /run/current-system ]; then
                      ln -sfn "$(readlink -f /run/current-system)" /nix/var/nix/profiles/system-1-link
                      ln -sfn system-1-link /nix/var/nix/profiles/system
                    fi
                  '';
                };
              })
          ];
        };

        # Standard workstation/desktop profile
        nadi-desktop = nixpkgs.lib.nixosSystem {
          inherit system;
          modules = [
            self.nixosModules.nadi-os
            ({ lib, ... }: {
              networking.hostName = lib.mkDefault "nadi";
              system.stateVersion = "25.05";
              nadi.enable = true;
            })
          ];
        };

        # Live installation ISO target (M5)
        nadi-iso = nixpkgs.lib.nixosSystem {
          inherit system;
          modules = [
            (import ./profiles/nadi-iso.nix {
              inherit self nixpkgs veyra;
            })
          ];
        };
      };

      checks.${system} = {
        vm-smoke = import ./tests/vm-smoke.nix {
          inherit self;
          pkgs = nixpkgs.legacyPackages.${system};
        };
        vm-sysd = import ./tests/vm-sysd.nix {
          inherit self;
          pkgs = nixpkgs.legacyPackages.${system};
        };
        vm-greeter-handoff = import ./tests/vm-greeter-handoff.nix {
          inherit self;
          pkgs = nixpkgs.legacyPackages.${system};
        };
        vm-m4-matrix = import ./tests/vm-m4-matrix.nix {
          inherit self;
          pkgs = nixpkgs.legacyPackages.${system};
        };
      };
    };
}
