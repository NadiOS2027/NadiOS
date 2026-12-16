{ config, lib, pkgs, ... }:

let
  cfg = config.nadi.flatpak;
  remote = cfg.nadiRemote;
  flatpakRepoFile = "/etc/flatpak/remotes.d/${remote.name}.flatpakrepo";
in
{
  options.nadi.flatpak = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable Flatpak sandboxed GUI application ecosystem alongside Veyra portals";
    };

    nadiRemote = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Preconfigure the Nadi OS Optimized Flatpak remote system-wide";
      };

      name = lib.mkOption {
        type = lib.types.str;
        default = "nadi";
        description = "System Flatpak remote name for Nadi OS Optimized applications";
      };

      title = lib.mkOption {
        type = lib.types.str;
        default = "Nadi OS Optimized";
        description = "Display title for the Nadi OS Optimized Flatpak remote";
      };

      url = lib.mkOption {
        type = lib.types.str;
        default = "https://flatpak.nadios.org/repo/";
        description = "OSTree repository URL for the Nadi OS Optimized Flatpak remote";
      };

      homepage = lib.mkOption {
        type = lib.types.str;
        default = "https://flatpak.nadios.org/";
        description = "Homepage URL for the Nadi OS Optimized Flatpak remote";
      };

      icon = lib.mkOption {
        type = lib.types.str;
        default = "https://flatpak.nadios.org/logo.svg";
        description = "Icon URL for the Nadi OS Optimized Flatpak remote";
      };

      gpgKeyBase64 = lib.mkOption {
        type = lib.types.str;
        default = "mQINBGshRiUBEADInWSY8wWtlJT1iem4CM7CGHjL1BaxWpWKx64H3jC1ETWXNACeqq//kqUQ6sPdtlePKDCVe0BcCKbNO/y1xCypjG7IG/PVvxvqMnC42tc0yIKCzTxGsZF7e1H+HPmu/IPMk4U7J4bJxpTNinXgw40EmRPimJZ94GMKK7EZWCujYgjhLQaNacoa+c4Ybr2BnjPzB2myQ1ZyeEoLYN4TjtAlUgo6lBk/z5FmQnBGH+m8RQA4Z73/Cuiyo8UaydokLjdJmtUuKXPVUcdVYzqpLCot/jElLPCVVaGhTGRaYUD5adREiAKdUc+fTuUIJxzURgTE8wMNYUBvb4xDF9odV2D81ruA5++CsMPA3lI6OCnlidVmZQCaSV3FRt3GR1vrYo4qCDSIws7o/TFYi+d5UvG8XgpNwzupsZWnXBtx9nvgUT4f+cgw9lDfzpECVB7UXjq+2qJkF3EmA4KF5yAaPXEMX0W0aNNuARegQ5+Q7gh1yS3LMnOkaFPHSVPIa1o23QWf8q4zF48uqQ7TgZg3VCGkv3Xb5ExvumPl2AI8CX+8Vrz69pkwpbZsHqkhaQItSBRy0szM78sqU6JWUs7+15FjhpSe5zEM8kB45snuRyG3rZaLZZNesaOkeSP/CvPG/j5c19r3kS4d1QbN361GLkyQE4ily1o02imRpXl6lz7E5QARAQABtClOYWRpIE9TIEZsYXRwYWsgUmVwbyA8ZmxhdHBha0BuYWRpb3Mub3JnPokCTgQTAQoAOBYhBCRihit7MYy+Hliid9V3UC2yEA4mBQJrIUYlAhsDBQsJCAcCBhUKCQgLAgQWAgMBAh4BAheAAAoJENV3UC2yEA4mtMIP/0pw5NFk8GHd/L5+boqbV8uJGGjrxKzsUA6FIJk64TL4YVcezEzvGYgx7woDdobJyfjXwl7/BmKbVoQcSrRivStLAsQhw4sAQ5oj+b4fIy4Oo7jzpDZh9yPs9u4YggpiiZ39God6UDJ0C716+BM2+kbjyC610Yl5d7K8PGkZ/Nig1woSySF3k3/Cb+xNlGUbrrqRq2/7G7t4sxPup3Z7cKR88H6gucFJsTQB2WgPKhE372vz78gJum2v9s2b8egR9Rtr7x1BrDUn/HCjxwElNVZ6EdoMM8o7fYuPvIsYTJfDuGyH9M9/0WGkodkzvfB1scscHop5BxZinruGFgFqOxKFws2xTsze2mNcgK9kipXgXEUihek5uwPOEnOqcU5jIhBlCF3HVSIsBwtKn2xfXi4ZWS74lU7K8TvmC0Wkn1fb5mGlP6pCsmrwnIEHXzbsKM06qNiTVKfIc+Cl5KyRgp0bhoaNIqktatCOjENFjU4kud94JlJAi28pzjs/YBAlhE8pZEahqJ6qEQ7mshwwN13f0gcDtwZpfGUaZctt8uexphTSOhkWBjN7IjMNVVoiIWrvA/L+myq+5qqxGRZhJFJdoa4I4JyHTxjPU9c6Ywm7XqnGKuRm03ll/sLkm5JvADg40MvLnZrIJ4KgJn07FL+9t52a6h3kApPaJ9JQexUR";
        description = "Base64-encoded GPG public key for verifying the Nadi OS Flatpak remote";
      };
    };
  };

  config = lib.mkIf (config.nadi.enable && cfg.enable) {
    services.flatpak.enable = true;

    environment.etc."flatpak/remotes.d/${remote.name}.flatpakrepo" = lib.mkIf remote.enable {
      text = ''
        [Flatpak Repo]
        Title=${remote.title}
        Url=${remote.url}
        Homepage=${remote.homepage}
        Comment=Applications tuned and packaged specifically for Nadi OS
        Description=Curated Flatpak repository providing Nadi OS Wayland, IME, HiDPI, and icon fixes
        Icon=${remote.icon}
        GPGKey=${remote.gpgKeyBase64}
      '';
    };

    systemd.services.nadi-flatpak-remote-init = lib.mkIf remote.enable {
      description = "Register Nadi OS Optimized Flatpak remote";
      wantedBy = [ "multi-user.target" ];
      after = [ "local-fs.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        ${pkgs.flatpak}/bin/flatpak remote-add --system --if-not-exists "${remote.name}" "${flatpakRepoFile}"
      '';
    };

    systemd.services.nadi-flatpak-desktop-sync = {
      description = "Configure Nadi OS portal, GTK, and cursor defaults for Flatpak";
      wantedBy = [ "multi-user.target" ];
      after = [ "local-fs.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        ${pkgs.flatpak}/bin/flatpak override --system \
          --env=GTK_USE_PORTAL=1 \
          --env=XCURSOR_PATH=/run/host/user-share/icons:/run/host/share/icons:/usr/share/icons \
          --filesystem=xdg-config/gtk-3.0:ro \
          --filesystem=xdg-config/gtk-4.0:ro \
          --filesystem=xdg-data/icons:ro
      '';
    };
  };
}
