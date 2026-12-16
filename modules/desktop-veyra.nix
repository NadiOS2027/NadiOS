{ config, lib, pkgs, ... }:

let
  hwValidatePkg = pkgs.writeShellScriptBin "nadi-hw-validate" (
    builtins.readFile ../scripts/hw-validate.sh
  );

  veyraRemoteDisplayPkg = pkgs.writers.writePython3Bin "veyra-remote-display" {
    doCheck = false;
  } (builtins.readFile ../scripts/veyra-remote-display.py);

  footRuntimePkg = pkgs.runCommand "foot-veyra-runtime-${pkgs.foot.version}" { } ''
    mkdir -p "$out/bin" "$out/share/doc/foot"
    ln -s "${pkgs.foot}/bin/foot" "$out/bin/foot"
    if [ -e "${pkgs.foot}/bin/footclient" ]; then
      ln -s "${pkgs.foot}/bin/footclient" "$out/bin/footclient"
    fi
    if [ -d "${pkgs.foot}/share/terminfo" ]; then
      ln -s "${pkgs.foot}/share/terminfo" "$out/share/terminfo"
    fi
    if [ -e "${pkgs.foot}/share/doc/foot/LICENSE" ]; then
      cp "${pkgs.foot}/share/doc/foot/LICENSE" "$out/share/doc/foot/LICENSE"
    fi
  '';

  chromiumPkg = pkgs.chromium.override {
    commandLineArgs = "--wayland-text-input-version=3";
  };

  nadiTerminalDesktop = lib.hiPrio (pkgs.writeTextDir "share/applications/org.veyra.Terminal.desktop" ''
    [Desktop Entry]
    Type=Application
    Name=Terminal
    Name[zh_CN]=终端
    Comment=Fast native Wayland terminal for Nadi OS
    Comment[zh_CN]=Nadi OS 原生高速 Wayland 终端
    Icon=org.veyra.Terminal
    Exec=veyra-terminal
    Terminal=false
    Categories=System;TerminalEmulator;
    Keywords=terminal;shell;console;command;prompt;foot;veyra;nadi;终端;命令行;控制台;
    StartupNotify=true
    StartupWMClass=org.veyra.Terminal
    DBusActivatable=false
  '');

  nadiFilesDesktop = lib.hiPrio (pkgs.writeTextDir "share/applications/org.veyra.Files.desktop" ''
    [Desktop Entry]
    Type=Application
    Name=Files
    Name[zh_CN]=文件
    Comment=Browse and manage files on Nadi OS
    Comment[zh_CN]=浏览与管理文件
    Icon=org.veyra.Files
    Exec=veyra-files %U
    Terminal=false
    Categories=System;FileManager;Utility;
    MimeType=inode/directory;
    Keywords=files;folders;manager;directory;veyra;nadi;文件;文件夹;文件管理器;
    StartupNotify=true
    DBusActivatable=false
  '');

  nadiArchiveDesktop = lib.hiPrio (pkgs.writeTextDir "share/applications/org.veyra.Archive.desktop" ''
    [Desktop Entry]
    Type=Application
    Name=Archive
    Name[zh_CN]=归档管理器
    GenericName=Archive Manager
    GenericName[zh_CN]=压缩与归档管理器
    Comment=Create, browse, and extract compressed archives on Nadi OS
    Comment[zh_CN]=创建、浏览与解压主流压缩归档文件
    Icon=org.veyra.Archive
    Exec=veyra-archive %U
    Terminal=false
    Categories=Utility;Archiving;Compression;Qt;
    MimeType=application/zip;application/x-7z-compressed;application/vnd.rar;application/x-rar;application/x-rar-compressed;application/x-tar;application/x-compressed-tar;application/x-bzip-compressed-tar;application/x-bzip2-compressed-tar;application/x-xz-compressed-tar;application/x-zstd-compressed-tar;application/x-lz4-compressed-tar;application/gzip;application/x-bzip2;application/x-xz;application/zstd;application/vnd.ms-cab-compressed;application/x-cd-image;application/vnd.debian.binary-package;application/x-rpm;application/x-cpio;
    Keywords=archive;compress;extract;zip;7z;rar;tar;zst;gz;xz;veyra;nadi;归档;压缩;解压;解压缩;
    StartupNotify=true
    DBusActivatable=false
  '');

  nadiViewerDesktop = lib.hiPrio (pkgs.writeTextDir "share/applications/org.veyra.Viewer.desktop" ''
    [Desktop Entry]
    Type=Application
    Name=Image Viewer
    Name[zh_CN]=图像查看器
    Comment=View images, inspect EXIF, and set desktop wallpaper
    Comment[zh_CN]=查看图片、检查 EXIF 信息并一键设为桌面壁纸
    Icon=org.veyra.Viewer
    Exec=veyra-viewer %U
    Terminal=false
    Categories=Graphics;Viewer;2DGraphics;
    MimeType=image/png;image/jpeg;image/webp;image/bmp;image/gif;image/svg+xml;image/avif;
    Keywords=image;photo;picture;viewer;exif;wallpaper;veyra;nadi;图片;图像;看图;壁纸;
    StartupNotify=true
  '');

  nadiBrandPkg = pkgs.runCommand "nadi-os-brand-1.0.0" { } ''
    mkdir -p \
      "$out/share/backgrounds/nadi" \
      "$out/share/nadi/brand" \
      "$out/share/icons/hicolor/scalable/apps"

    cp "${../brand/wallpapers/nadi-os-wallpaper-light-8k.png}" "$out/share/backgrounds/nadi/nadi-os-wallpaper-light-8k.png"
    cp "${../brand/wallpapers/nadi-os-wallpaper-dark-8k.png}" "$out/share/backgrounds/nadi/nadi-os-wallpaper-dark-8k.png"
    cp "${../brand/wallpapers/nadi-os-wallpaper-landscape-light-8k.png}" "$out/share/backgrounds/nadi/nadi-os-wallpaper-landscape-light-8k.jpg"
    cp "${../brand/wallpapers/nadi-os-wallpaper-landscape-dark-8k.png}" "$out/share/backgrounds/nadi/nadi-os-wallpaper-landscape-dark-8k.jpg"

    cp "${../brand/logo/nadi-os-mark.svg}" "$out/share/nadi/brand/nadi-os-mark.svg"
    cp "${../brand/logo/nadi-os-stacked.svg}" "$out/share/nadi/brand/nadi-os-stacked.svg"
    cp "${../brand/logo/nadi-os-horizontal.svg}" "$out/share/nadi/brand/nadi-os-horizontal.svg"
    cp "${../brand/logo/nadi-os-ascii.txt}" "$out/share/nadi/brand/nadi-os-ascii.txt"
    cp "${../brand/logo/nadi-os-mark.svg}" "$out/share/icons/hicolor/scalable/apps/nadios.svg"
  '';
in
{
  options.nadi.xwayland.enable = lib.mkEnableOption "Enable XWayland compatibility layer";

  config = lib.mkIf config.nadi.enable {
    programs.veyra = {
      enable = true;
      defaultsToml = lib.mkDefault ''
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
        default_prism_mode = "auto"

        [desktop]
        default_column_width_percent = 80

        [input]
        ime_enabled = true
        ime_engine = "fcitx5"
      '';
    };

    services.udisks2.enable = lib.mkDefault true;
    services.gvfs.enable = lib.mkDefault true;
    services.upower.enable = lib.mkDefault true;
    services.power-profiles-daemon.enable = lib.mkDefault true;
    services.dbus.enable = true;
    security.polkit.enable = true;
    security.pam.services.veyra-lock = lib.mkDefault { };
    environment.sessionVariables = {
      VEYRA_PAM_SERVICE = lib.mkDefault "veyra-lock";
      TERMINAL = lib.mkDefault "veyra-terminal";
      BROWSER = lib.mkDefault "chromium";
      NIXOS_OZONE_WL = lib.mkDefault "1";
      GTK_USE_PORTAL = lib.mkDefault "1";
      QT_WAYLAND_DISABLE_WINDOWDECORATION = lib.mkDefault "1";
    };

    programs.dconf = {
      enable = lib.mkDefault true;
      profiles.user.databases = [
        {
          settings."org/gnome/desktop/wm/preferences" = {
            button-layout = ":";
          };
        }
      ];
    };

    xdg.mime = {
      enable = lib.mkDefault true;
      defaultApplications = lib.mkDefault {
        "inode/directory" = "org.veyra.Files.desktop";
        "image/png" = "org.veyra.Viewer.desktop";
        "image/jpeg" = "org.veyra.Viewer.desktop";
        "image/webp" = "org.veyra.Viewer.desktop";
        "image/gif" = "org.veyra.Viewer.desktop";
        "image/bmp" = "org.veyra.Viewer.desktop";
        "image/svg+xml" = "org.veyra.Viewer.desktop";
        "image/tiff" = "org.veyra.Viewer.desktop";
        "image/avif" = "org.veyra.Viewer.desktop";
        "x-scheme-handler/http" = "chromium-browser.desktop";
        "x-scheme-handler/https" = "chromium-browser.desktop";
        "text/html" = "chromium-browser.desktop";
        "application/xhtml+xml" = "chromium-browser.desktop";
        "audio/flac" = "org.veyra.Music.desktop";
        "audio/mpeg" = "org.veyra.Music.desktop";
        "audio/mp4" = "org.veyra.Music.desktop";
        "audio/ogg" = "org.veyra.Music.desktop";
        "audio/opus" = "org.veyra.Music.desktop";
        "audio/wav" = "org.veyra.Music.desktop";
        "audio/x-wav" = "org.veyra.Music.desktop";
        "audio/aac" = "org.veyra.Music.desktop";
        "audio/webm" = "org.veyra.Music.desktop";
        "audio/x-m4a" = "org.veyra.Music.desktop";
        "audio/x-mpegurl" = "org.veyra.Music.desktop";
        "application/x-mpegurl" = "org.veyra.Music.desktop";
        "video/mp4" = "org.veyra.Video.desktop";
        "video/x-matroska" = "org.veyra.Video.desktop";
        "video/webm" = "org.veyra.Video.desktop";
        "video/quicktime" = "org.veyra.Video.desktop";
        "video/x-msvideo" = "org.veyra.Video.desktop";
        "video/mpeg" = "org.veyra.Video.desktop";
        "video/ogg" = "org.veyra.Video.desktop";
        "video/x-flv" = "org.veyra.Video.desktop";
        "video/x-ms-wmv" = "org.veyra.Video.desktop";
        "video/mp2t" = "org.veyra.Video.desktop";
        "video/3gpp" = "org.veyra.Video.desktop";
        "application/zip" = "org.veyra.Archive.desktop";
        "application/x-7z-compressed" = "org.veyra.Archive.desktop";
        "application/vnd.rar" = "org.veyra.Archive.desktop";
        "application/x-rar" = "org.veyra.Archive.desktop";
        "application/x-rar-compressed" = "org.veyra.Archive.desktop";
        "application/x-tar" = "org.veyra.Archive.desktop";
        "application/x-compressed-tar" = "org.veyra.Archive.desktop";
        "application/x-bzip-compressed-tar" = "org.veyra.Archive.desktop";
        "application/x-bzip2-compressed-tar" = "org.veyra.Archive.desktop";
        "application/x-xz-compressed-tar" = "org.veyra.Archive.desktop";
        "application/x-zstd-compressed-tar" = "org.veyra.Archive.desktop";
        "application/x-lz4-compressed-tar" = "org.veyra.Archive.desktop";
        "application/gzip" = "org.veyra.Archive.desktop";
        "application/x-bzip2" = "org.veyra.Archive.desktop";
        "application/x-xz" = "org.veyra.Archive.desktop";
        "application/zstd" = "org.veyra.Archive.desktop";
        "application/vnd.ms-cab-compressed" = "org.veyra.Archive.desktop";
      };
    };

    environment.etc."xdg/foot/foot.ini".text = lib.mkDefault ''
      [main]
      font=CaskaydiaCove Nerd Font:size=11,Noto Sans CJK SC:size=11
      pad=12x10

      [colors-dark]
      alpha=0.95
      background=1e1e2e
      foreground=cdd6f4
      regular0=45475a
      regular1=f38ba8
      regular2=a6e3a1
      regular3=f9e2af
      regular4=89b4fa
      regular5=f5c2e7
      regular6=94e2d5
      regular7=bac2de
      bright0=585b70
      bright1=f38ba8
      bright2=a6e3a1
      bright3=f9e2af
      bright4=89b4fa
      bright5=f5c2e7
      bright6=94e2d5
      bright7=a6adc8

      [colors-light]
      alpha=0.95
      background=eff1f5
      foreground=4c4f69
      regular0=bcc0cc
      regular1=d20f39
      regular2=40a02b
      regular3=df8e1d
      regular4=1e66f5
      regular5=ea76cb
      regular6=179299
      regular7=5c5f77
      bright0=acb0be
      bright1=d20f39
      bright2=40a02b
      bright3=df8e1d
      bright4=1e66f5
      bright5=ea76cb
      bright6=179299
      bright7=6c6f85
    '';

    systemd.user.targets.veyra-graphical-session = {
      description = "Veyra Wayland Graphical Session";
      bindsTo = [ "graphical-session.target" ];
      wants = [ "graphical-session-pre.target" ];
      after = [ "graphical-session-pre.target" ];
    };

    systemd.user.services.veyra-polkit-agent = {
      description = "Veyra Polkit Authentication Agent";
      wantedBy = [ "veyra-graphical-session.target" ];
      partOf = [ "veyra-graphical-session.target" ];
      after = [ "veyra-graphical-session.target" ];
      serviceConfig = {
        Type = "simple";
        Environment = [ "QT_QPA_PLATFORM=wayland;xcb" ];
        ExecStart = "/run/current-system/sw/bin/veyra-polkit-agent";
        Restart = "on-failure";
        RestartSec = 1;
      };
    };

    systemd.user.services.veyra-udiskie = {
      description = "Veyra USB Storage Auto-Mounter (udiskie)";
      wantedBy = [ "veyra-graphical-session.target" ];
      partOf = [ "veyra-graphical-session.target" ];
      after = [ "veyra-graphical-session.target" ];
      serviceConfig = {
        Type = "simple";
        ExecStart = "${pkgs.udiskie}/bin/udiskie --automount --no-tray --notify";
        Restart = "on-failure";
        RestartSec = 2;
      };
    };

    systemd.user.services.nadi-link = {
      description = "Link to Nadi OS mTLS LAN Daemon (org.nadios.Link1)";
      wantedBy = [ "veyra-graphical-session.target" ];
      partOf = [ "veyra-graphical-session.target" ];
      after = [ "veyra-graphical-session.target" ];
      serviceConfig = {
        Type = "simple";
        ExecStart = "/run/current-system/sw/bin/nadi-link daemon";
        Restart = "on-failure";
        RestartSec = 2;
      };
    };

    systemd.user.services.veyra-xwayland-satellite = lib.mkIf config.nadi.xwayland.enable {
      description = "Rootless XWayland Bridge for Veyra (xwayland-satellite)";
      wantedBy = [ "veyra-graphical-session.target" ];
      partOf = [ "veyra-graphical-session.target" ];
      after = [ "veyra-graphical-session.target" ];
      serviceConfig = let
        postStartScript = pkgs.writeShellScript "veyra-xwayland-satellite-post-start" ''
          ${pkgs.systemd}/bin/systemctl --user set-environment DISPLAY=:0
          ${pkgs.dbus}/bin/dbus-update-activation-environment --systemd DISPLAY=:0
          if [ -f "$HOME/.config/xsettingsd/Xresources" ]; then
            DISPLAY=:0 ${pkgs.xrdb}/bin/xrdb -merge "$HOME/.config/xsettingsd/Xresources" || true
          fi
        '';
      in {
        Type = "notify";
        NotifyAccess = "all";
        UnsetEnvironment = [ "DISPLAY" ];
        Environment = [ "RUST_LOG=info" ];
        ExecStart = "${pkgs.xwayland-satellite}/bin/xwayland-satellite :0";
        ExecStartPost = "${postStartScript}";
        ExecStopPost = "-${pkgs.systemd}/bin/systemctl --user unset-environment DISPLAY";
        Restart = "on-failure";
        RestartSec = 1;
      };
    };

    systemd.user.services.veyra-xsettingsd = lib.mkIf config.nadi.xwayland.enable {
      description = "XSettings Daemon for Veyra XWayland (DPI, Cursor, Theme)";
      wantedBy = [ "veyra-graphical-session.target" ];
      partOf = [ "veyra-graphical-session.target" ];
      after = [ "veyra-xwayland-satellite.service" ];
      requires = [ "veyra-xwayland-satellite.service" ];
      serviceConfig = let
        preStartScript = pkgs.writeShellScript "veyra-xsettingsd-pre-start" ''
          cfg_dir="''${XDG_CONFIG_HOME:-$HOME/.config}/xsettingsd"
          cfg_file="$cfg_dir/xsettingsd.conf"
          mkdir -p "$cfg_dir"
          if [ ! -f "$cfg_file" ]; then
            cat > "$cfg_file" <<'EOF'
Net/ThemeName "Adwaita-dark"
Gtk/ApplicationPreferDarkTheme 1
Gtk/CursorThemeName "Bibata-Material-Pink-Pastel"
Gtk/CursorThemeSize 24
Xft/DPI 98304
Xft/Antialias 1
Xft/Hinting 1
Xft/HintStyle "hintslight"
Xft/RGBA "rgb"
Gdk/WindowScalingFactor 1
Gdk/UnscaledDPI 98304
EOF
          fi
        '';
      in {
        Type = "simple";
        Environment = [ "DISPLAY=:0" ];
        ExecStartPre = "${preStartScript}";
        ExecStart = "${pkgs.xsettingsd}/bin/xsettingsd -c %h/.config/xsettingsd/xsettingsd.conf";
        ExecReload = "${pkgs.coreutils}/bin/kill -HUP $MAINPID";
        Restart = "on-failure";
        RestartSec = 1;
      };
    };

    networking.networkmanager.enable = lib.mkDefault true;
    hardware.bluetooth.enable = lib.mkDefault true;
    networking.firewall.allowedUDPPorts = [ 45886 ];
    networking.firewall.allowedTCPPorts = [ 45887 ];

    programs.xwayland.enable = lib.mkIf config.nadi.xwayland.enable (lib.mkDefault true);

    environment.pathsToLink = [ "/share/nadi" ];

    environment.systemPackages = with pkgs; [
      footRuntimePkg
      chromiumPkg
      nadiTerminalDesktop
      nadiFilesDesktop
      nadiArchiveDesktop
      nadiViewerDesktop
      nadiBrandPkg
      vim
      git
      wf-recorder
      libnotify
      pulseaudio
      grim
      slurp
      xdg-utils
      ddcutil
      brightnessctl
      _7zz
      libarchive
      unar
      zstd
      udiskie
      exfatprogs
      dosfstools
      ntfs3g
      hwValidatePkg
      veyraRemoteDisplayPkg
    ] ++ lib.optionals config.nadi.xwayland.enable [
      pkgs.xwayland
      pkgs.xwayland-satellite
      pkgs.xsettingsd
      pkgs.xrdb
    ];
  };
}
