{ config, lib, pkgs, ... }:

{
  config = lib.mkIf config.nadi.enable {
    # Allow timedatectl / Nexus timezone changes without requiring nixos-rebuild (Path B)
    time.timeZone = lib.mkDefault null;

    i18n.defaultLocale = lib.mkDefault "zh_CN.UTF-8";
    i18n.supportedLocales = lib.mkDefault [
      "zh_CN.UTF-8/UTF-8"
      "zh_SG.UTF-8/UTF-8"
      "zh_TW.UTF-8/UTF-8"
      "zh_HK.UTF-8/UTF-8"
      "en_US.UTF-8/UTF-8"
      "en_GB.UTF-8/UTF-8"
      "en_SG.UTF-8/UTF-8"
      "en_HK.UTF-8/UTF-8"
      "en_AU.UTF-8/UTF-8"
      "en_CA.UTF-8/UTF-8"
    ];

    i18n.inputMethod = {
      enable = lib.mkDefault true;
      type = lib.mkDefault "fcitx5";
      fcitx5.waylandFrontend = true;
      fcitx5.addons = with pkgs; [
        qt6Packages.fcitx5-chinese-addons
        fcitx5-rime
        fcitx5-gtk
      ];
    };

    environment.sessionVariables = {
      QT_IM_MODULES = "wayland;fcitx;ibus";
    };

    environment.etc."xdg/fcitx5/conf/classicui.conf".text = lib.mkDefault ''
      Vertical Candidate List=False
      WheelForPaging=True
      Font="Sans 11"
      MenuFont="Sans 11"
      TrayFont="Sans Bold 11"
      Theme=veyra-monet
      DarkTheme=veyra-monet
      UseDarkTheme=False
      UseAccentColor=False
      PerScreenDPI=True
      ForceWaylandDPI=0
      EnableFractionalScale=True
    '';

    fonts = {
      enableDefaultPackages = true;
      packages = with pkgs; [
        noto-fonts
        noto-fonts-cjk-sans
        noto-fonts-color-emoji
        nerd-fonts.caskaydia-cove
        material-symbols
      ];
    };
  };
}
