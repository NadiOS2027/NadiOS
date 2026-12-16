{ config, lib, pkgs, ... }:

{
  config = lib.mkIf config.nadi.enable {
    xdg.portal = {
      enable = true;
      xdgOpenUsePortal = true;
      extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
      config = {
        veyra = {
          default = lib.mkDefault [ "veyra" "gtk" ];
          "org.freedesktop.impl.portal.Settings" = lib.mkDefault [ "veyra" ];
          "org.freedesktop.impl.portal.AppChooser" = lib.mkDefault [ "veyra" ];
          "org.freedesktop.impl.portal.FileChooser" = lib.mkDefault [ "veyra" ];
          "org.freedesktop.impl.portal.Access" = lib.mkDefault [ "veyra" ];
          "org.freedesktop.impl.portal.Screenshot" = lib.mkDefault [ "veyra" ];
          "org.freedesktop.impl.portal.ScreenCast" = lib.mkDefault [ "veyra" ];
          "org.freedesktop.impl.portal.GlobalShortcuts" = lib.mkDefault [ "veyra" ];
        };
        common = {
          default = lib.mkDefault [ "veyra" "gtk" ];
          "org.freedesktop.impl.portal.Settings" = lib.mkDefault [ "veyra" ];
          "org.freedesktop.impl.portal.AppChooser" = lib.mkDefault [ "veyra" ];
          "org.freedesktop.impl.portal.FileChooser" = lib.mkDefault [ "veyra" ];
          "org.freedesktop.impl.portal.Access" = lib.mkDefault [ "veyra" ];
          "org.freedesktop.impl.portal.Screenshot" = lib.mkDefault [ "veyra" ];
          "org.freedesktop.impl.portal.ScreenCast" = lib.mkDefault [ "veyra" ];
          "org.freedesktop.impl.portal.GlobalShortcuts" = lib.mkDefault [ "veyra" ];
        };
      };
    };
  };
}
