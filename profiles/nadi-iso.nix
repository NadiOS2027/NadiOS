{ self, nixpkgs, veyra }:
{ config, lib, pkgs, ... }:

let
  system = pkgs.stdenv.hostPlatform.system;
  rawSelfDate = self.lastModifiedDate or "19700101000000";
  rawIsoDate =
    if builtins.substring 0 4 rawSelfDate != "1970"
    then rawSelfDate
    else (nixpkgs.lastModifiedDate or "20261209000000");
  isoBuildDate = "${builtins.substring 0 4 rawIsoDate}.${builtins.substring 4 2 rawIsoDate}.${builtins.substring 6 2 rawIsoDate}";

  installedBaseline = nixpkgs.lib.nixosSystem {
    inherit system;
    modules = [
      self.nixosModules.nadi-os
      ./nadi-installed-base.nix
      {
        fileSystems."/" = {
          device = "/dev/disk/by-label/NADI_ROOT";
          fsType = "btrfs";
          options = [ "subvol=@" "compress=zstd" "noatime" ];
        };
        fileSystems."/home" = {
          device = "/dev/disk/by-label/NADI_ROOT";
          fsType = "btrfs";
          options = [ "subvol=@home" "compress=zstd" "noatime" ];
        };
        fileSystems."/nix" = {
          device = "/dev/disk/by-label/NADI_ROOT";
          fsType = "btrfs";
          options = [ "subvol=@nix" "compress=zstd" "noatime" ];
        };
        fileSystems."/var/log" = {
          device = "/dev/disk/by-label/NADI_ROOT";
          fsType = "btrfs";
          options = [ "subvol=@log" "compress=zstd" "noatime" ];
        };
        fileSystems."/boot" = {
          device = "/dev/disk/by-label/NADIEFI";
          fsType = "vfat";
          options = [ "fmask=0077" "dmask=0077" ];
        };
      }
    ];
  };

  installedToggleBaseline = nixpkgs.lib.nixosSystem {
    inherit system;
    modules = [
      self.nixosModules.nadi-os
      ./nadi-installed-base.nix
      {
        boot.loader.efi.canTouchEfiVariables = false;
        hardware.cpu.intel.npu.enable = true;
        hardware.cpu.intel.updateMicrocode = true;
        hardware.cpu.amd.updateMicrocode = true;
        nadi.managedState = {
          schema_version = 1;
          hostName = "nadi";
          locale = "en_US.UTF-8";
          nvidiaEnable = false;
          nvidiaOpen = true;
          flatpakEnable = true;
          linyapsEnable = true;
          xwaylandEnable = true;
          greeterMode = "session-lock";
          defaultUser = "nadi";
          extraPackages = [ ];
        };
        fileSystems."/" = {
          device = "/dev/disk/by-label/NADI_ROOT";
          fsType = "btrfs";
          options = [ "subvol=@" "compress=zstd" "noatime" ];
        };
        fileSystems."/boot" = {
          device = "/dev/disk/by-label/NADIEFI";
          fsType = "vfat";
        };
      }
    ];
  };

  allPkgOutputs =
    let
      extraTogglePkgs = [
        pkgs.xwayland
        pkgs.flatpak
        pkgs.linyaps
        pkgs.linyaps-box
        pkgs.linyaps-web-store-installer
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
        pkgs.microcode-intel
        pkgs.microcode-amd
        pkgs.zstd
        pkgs.cpio
        pkgs.gzip
        pkgs.gnutar
        pkgs.kmod
        pkgs.kbd
        pkgs.e2fsprogs
        pkgs.btrfs-progs
        pkgs.dosfstools
        pkgs.util-linux
        pkgs.systemd
        pkgs.mkfontscale
        pkgs.procps
        pkgs.makeInitrdNGTool
        pkgs.nixos-init
        pkgs.nukeReferences
        pkgs.kmod.dev
        pkgs.bcache-tools
        pkgs.lvm2.bin
        pkgs.pcsclite.lib
        pkgs.libfido2
        pkgs.kmod-blacklist-ubuntu
        pkgs.kmod-debian-aliases
        pkgs.util-linuxMinimal.bin
        pkgs.shadow
        pkgs.glibc
        pkgs.ncurses
        pkgs.plymouth
        (pkgs.buildPackages.callPackage "${nixpkgs}/pkgs/pkgs-lib/formats/json2x/package.nix" { })
        pkgs.shellcheck-minimal
        installedBaseline.config.boot.kernelPackages.kernel.modules
        installedBaseline.config.hardware.firmware
      ];
      allPkgs = installedBaseline.config.environment.systemPackages
        ++ installedToggleBaseline.config.environment.systemPackages
        ++ extraTogglePkgs;
      outputsFor = p:
        let
          want = lib.unique ((p.meta.outputsToInstall or [ (p.outputName or "out") ]) ++ installedBaseline.config.environment.extraOutputsToInstall);
        in
        [ p ] ++ builtins.concatMap (o: lib.optional (p ? ${o}) p.${o}) want;
    in
    builtins.concatMap outputsFor allPkgs;

  offlineInstallExtraPaths = [
    installedToggleBaseline.config.system.build.toplevel
  ] ++ installedBaseline.config.system.checks ++ allPkgOutputs;

  veyraCleanSource = pkgs.runCommand "veyra-clean-source" { } ''
    mkdir -p "$out"
    ${pkgs.gnutar}/bin/tar -C "${veyra}" \
      --exclude='target' \
      --exclude='build' \
      --exclude='.git' \
      --exclude='.dart_tool' \
      --exclude='ephemeral' \
      --exclude='result' \
      --exclude='result-*' \
      -cf - . | ${pkgs.gnutar}/bin/tar -C "$out" -xf -
  '';

  nadiCleanSource = pkgs.runCommand "nadi-clean-source" { } ''
    mkdir -p "$out"
    ${pkgs.gnutar}/bin/tar -C "${self}" \
      --exclude='target' \
      --exclude='build' \
      --exclude='.git' \
      --exclude='result' \
      --exclude='result-*' \
      -cf - . | ${pkgs.gnutar}/bin/tar -C "$out" -xf -
    chmod u+w "$out"
    printf '%s\n' "${isoBuildDate}" > "$out/BUILD_DATE"
  '';

  liveSessionScript = pkgs.writeShellScript "nadi-live-session" ''
    exec > >(${pkgs.systemd}/bin/systemd-cat -t nadi-live) 2>&1
    export PATH="/run/wrappers/bin:/run/current-system/sw/bin:$PATH"
    export QT_QPA_PLATFORM=wayland
    i=0
    while [ "$i" -lt 50 ]; do
      for d in /dev/dri/card*; do
        [ -e "$d" ] && break 2
      done
      ${pkgs.coreutils}/bin/sleep 0.1
      i=$((i + 1))
    done

    (
      uid="$(${pkgs.coreutils}/bin/id -u)"
      export XDG_RUNTIME_DIR="/run/user/$uid"
      export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
      export XDG_SESSION_TYPE="wayland"
      export XDG_CURRENT_DESKTOP="Veyra"
      export XDG_SESSION_DESKTOP="Veyra"
      export QT_QPA_PLATFORM="wayland;xcb"
      export QT_IM_MODULES="wayland;fcitx;ibus"
      export XMODIFIERS="@im=fcitx"
      j=0
      shell_ready=0
      while [ "$j" -lt 80 ]; do
        w=""
        for cand in "$XDG_RUNTIME_DIR"/wayland-*; do
          case "$cand" in
            *.lock) continue ;;
          esac
          if [ -S "$cand" ]; then
            w="$cand"
            break
          fi
        done
        ipc=""
        for icand in "$XDG_RUNTIME_DIR"/veyra-ipc-*.sock; do
          if [ -S "$icand" ]; then
            ipc="$icand"
            break
          fi
        done
        if [ -n "$w" ] && [ -n "$ipc" ] && [ -S "$XDG_RUNTIME_DIR/bus" ]; then
          bus_list="$(${pkgs.systemd}/bin/busctl --user list 2>/dev/null || true)"
          if printf '%s\n' "$bus_list" | grep -q org.veyra.Services1; then
            if printf '%s\n' "$bus_list" | grep -q org.kde.StatusNotifierWatcher; then
              export WAYLAND_DISPLAY="''${w##*/}"
              export VEYRA_IPC_SOCKET="$ipc"
              shell_ready=1
              break
            elif [ "$j" -ge 60 ]; then
              export WAYLAND_DISPLAY="''${w##*/}"
              export VEYRA_IPC_SOCKET="$ipc"
              break
            fi
          fi
        fi
        ${pkgs.coreutils}/bin/sleep 0.25
        j=$((j + 1))
      done
      if [ -n "''${WAYLAND_DISPLAY:-}" ]; then
        if [ "$shell_ready" = "1" ]; then
          ${pkgs.coreutils}/bin/sleep 0.35
        fi
        exec nadi-installer
      fi
    ) &

    exec veyra-session --scale auto
  '';
in
{
  imports = [
    self.nixosModules.nadi-os
    "${nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-base.nix"
  ];

  isoImage = {
    edition = "veyra";
    volumeID = "NADI_OS_LIVE";
    squashfsCompression = lib.mkDefault "zstd -Xcompression-level 6";
    storeContents = lib.mkAfter ([
      config.system.build.toplevel
      installedBaseline.config.system.build.toplevel
      installedBaseline.config.system.build.initialRamdisk
      nixpkgs
      veyraCleanSource
      veyra.inputs.m3shapes
      nadiCleanSource
    ] ++ offlineInstallExtraPaths);
  };

  networking.hostName = lib.mkForce "nadi-live";
  system.stateVersion = "25.05";
  boot.kernelParams = lib.mkAfter [ "console=ttyS0,115200n8" "console=tty0" ];

  nadi = {
    enable = true;
    oobe.enable = true;
    greeter.enable = lib.mkForce false;
    sysd.enable = lib.mkForce false;
    managedState = {
      schema_version = 1;
      hostName = "nadi-live";
      locale = "zh_CN.UTF-8";
      nvidiaEnable = false;
      nvidiaOpen = true;
      flatpakEnable = false;
      linyapsEnable = false;
      xwaylandEnable = true;
      greeterMode = "session-lock";
      defaultUser = null;
      extraPackages = [ ];
    };
  };

  # Ensure graphical fonts stay enabled on the Live ISO and preserve auto-recommended display scaling
  programs.veyra.defaultsToml = ''
    schema_version = 1

    [appearance]
    color_scheme = "dark"
    accent_color = "#f38ba8"

    [shell]
    wallpaper_path = "/run/current-system/sw/share/backgrounds/nadi/nadi-os-wallpaper-dark-8k.png"
    wallpaper_dark_path = "/run/current-system/sw/share/backgrounds/nadi/nadi-os-wallpaper-dark-8k.png"
    wallpaper_light_path = "/run/current-system/sw/share/backgrounds/nadi/nadi-os-wallpaper-light-8k.png"

    [display]
    default_scale = 1.0
    auto_scale = true
    default_prism_mode = "auto"

    [desktop]
    default_column_width_percent = 80

    [input]
    ime_enabled = true
    ime_engine = "fcitx5"
  '';
  fonts.fontconfig.enable = lib.mkForce true;
  services.getty.autologinUser = lib.mkForce null;

  users.users.live = {
    isNormalUser = true;
    description = "Nadi Live User";
    extraGroups = [
      "wheel"
      "networkmanager"
      "video"
      "audio"
      "input"
      "seat"
      "kvm"
      "render"
    ];
    initialHashedPassword = "";
  };

  services.greetd = {
    enable = true;
    settings = lib.mkForce {
      terminal.vt = 1;
      default_session = {
        command = "${liveSessionScript}";
        user = "live";
      };
    };
  };

  security.polkit.extraConfig = lib.mkAfter ''
    polkit.addRule(function(action, subject) {
      var prog = action.lookup("program") || "";
      if (subject.user == "live" &&
          (action.id == "org.nadios.installer.install" ||
           (action.id == "org.freedesktop.policykit.exec" && prog.indexOf("nadi-install-backend") >= 0))) {
        return polkit.Result.YES;
      }
    });
  '';

  environment.etc."nadi-iso-sources/nixpkgs".source = "${nixpkgs}";
  environment.etc."nadi-iso-sources/m3shapes".source = "${veyra.inputs.m3shapes}";
  environment.etc."nadi-iso-sources/veyra".source = "${veyraCleanSource}";
  environment.etc."nadi-iso-sources/nadi".source = "${nadiCleanSource}";
  environment.etc."nadi-iso-offline-paths".text =
    lib.concatStringsSep "\n" (map toString offlineInstallExtraPaths) + "\n";

  environment.systemPackages = with pkgs; [
    parted
    btrfs-progs
    dosfstools
    efibootmgr
    pciutils
    util-linux
    nixos-install-tools
  ];
}
