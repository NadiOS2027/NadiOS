{ config, lib, pkgs, ... }:

let
  darkTarball = pkgs.fetchurl {
    url = "https://github.com/SakibShahariar/material-bibata-cursor/releases/download/v1.5.0/bibata-material-dark-v1.5.0.tar.gz";
    hash = "sha256-igz93WB4fGWgeM5JS1cIwdaPPldhGP3gcBlJ7bQMugQ=";
  };

  lightTarball = pkgs.fetchurl {
    url = "https://github.com/SakibShahariar/material-bibata-cursor/releases/download/v1.5.0/bibata-material-light-v1.5.0.tar.gz";
    hash = "sha256-245BAlvlKr0hHeZIXLErQRBY996BEha8D0lcewShNks=";
  };

  upstreamLicense = pkgs.fetchurl {
    url = "https://raw.githubusercontent.com/SakibShahariar/material-bibata-cursor/v1.5.0/LICENSE";
    hash = "sha256-8giLGZOPHlo+EEnPFBEwtBCviJUmwRiJi4C+WB19km0=";
  };

  materialBibataCursorPkg = pkgs.runCommand "material-bibata-cursor-1.5.0" { } ''
    work=$(mktemp -d)
    mkdir -p "$out/share/icons" "$out/share/doc/material-bibata-cursor"

    tar -xzf "${darkTarball}" -C "$work"
    tar -xzf "${lightTarball}" -C "$work"

    for dir in "$work"/bibata-material-*/Bibata-Material-*; do
      [ -d "$dir" ] || continue
      name=$(basename "$dir")
      dst="$out/share/icons/$name"
      mkdir -p "$dst"
      if [ -f "$dir/index.theme" ]; then
        cp "$dir/index.theme" "$dst/index.theme"
      fi
      if [ -d "$dir/cursors" ]; then
        cp -a "$dir/cursors" "$dst/cursors"
      fi
      if [ -d "$dir/cursors_scalable" ]; then
        cp -a "$dir/cursors_scalable" "$dst/cursors_scalable"
      fi
    done

    cp "${upstreamLicense}" "$out/share/doc/material-bibata-cursor/LICENSE"
    rm -rf "$work"
  '';

  defaultCursorThemePkg = lib.hiPrio (pkgs.writeTextDir "share/icons/default/index.theme" ''
    [Icon Theme]
    Name=Default
    Comment=Default Cursor Theme
    Inherits=Bibata-Material-Pink-Pastel
  '');
in
{
  config = lib.mkIf config.nadi.enable {
    environment.systemPackages = [
      materialBibataCursorPkg
      defaultCursorThemePkg
    ];

    environment.sessionVariables = {
      XCURSOR_THEME = lib.mkDefault "Bibata-Material-Pink-Pastel";
      XCURSOR_SIZE = lib.mkDefault "24";
    };

    environment.etc."gtk-3.0/settings.ini".text = lib.mkDefault ''
      [Settings]
      gtk-cursor-theme-name=Bibata-Material-Pink-Pastel
      gtk-cursor-theme-size=24
      gtk-decoration-layout=:
    '';

    environment.etc."gtk-4.0/settings.ini".text = lib.mkDefault ''
      [Settings]
      gtk-cursor-theme-name=Bibata-Material-Pink-Pastel
      gtk-cursor-theme-size=24
      gtk-decoration-layout=:
    '';

    environment.etc."xdg/gtk-3.0/settings.ini".text = lib.mkDefault ''
      [Settings]
      gtk-cursor-theme-name=Bibata-Material-Pink-Pastel
      gtk-cursor-theme-size=24
      gtk-decoration-layout=:
    '';

    environment.etc."xdg/gtk-4.0/settings.ini".text = lib.mkDefault ''
      [Settings]
      gtk-cursor-theme-name=Bibata-Material-Pink-Pastel
      gtk-cursor-theme-size=24
      gtk-decoration-layout=:
    '';
  };
}
