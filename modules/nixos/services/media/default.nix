{
  pkgs,
  lib,
  namespace,
  config,
  ...
}: let
  inherit (lib) mkIf mkEnableOption mkOption;
  inherit (lib.types) str;

  cfg = config.${namespace}.services.media;
  sonarr = cfg.servarr.sonarr;
  radarr = cfg.servarr.radarr;
in {
  options.${namespace}.services.media = {
    enable = mkEnableOption "Enable media services";

    user = mkOption {
      type = str;
      default = "media";
    };

    group = mkOption {
      type = str;
      default = "media";
    };

    path = mkOption {
      type = str;
      default = "/var/media";
    };
  };

  config = mkIf cfg.enable {
    #=========================================================================
    # Dependencies
    #=========================================================================
    environment.systemPackages = with pkgs; [
      podman-tui
    ];

    #=========================================================================
    # Prepare system
    #=========================================================================
    users = {
      users.${cfg.user} = {
        isSystemUser = true;
        group = cfg.group;
      };
      groups.${cfg.group} = {};
    };

    systemd.tmpfiles.rules = [
      "d '${cfg.path}/qbittorrent' 0770 ${cfg.user} ${cfg.group} - -"
      "d '${cfg.path}/sabnzbd' 0770 ${cfg.user} ${cfg.group} - -"
      "d '${cfg.path}/downloads/incomplete' 0770 ${cfg.user} ${cfg.group} - -"
      "d '${cfg.path}/downloads/done' 0770 ${cfg.user} ${cfg.group} - -"
    ];

    #=========================================================================
    # Services
    #=========================================================================
    services = {
      bazarr = {
        enable = true;
        openFirewall = true;
        user = cfg.user;
        group = cfg.group;
        settings = {
          general = {
            port = 2050;
            use_sonarr = sonarr.enable;
            use_radarr = radarr.enable;
          };
          sonarr = mkIf sonarr.enable {
            ip = "127.0.0.1";
            inherit (sonarr) port;
            apikey._secret = config.sops.secrets."sonarr/apikey".path;
          };
          radarr = mkIf radarr.enable {
            ip = "127.0.0.1";
            inherit (radarr) port;
            apikey._secret = config.sops.secrets."radarr/apikey".path;
          };
        };
      };

      postgresql = {
        enable = true;
      };
    };

    sops.secrets = {
      "sonarr/apikey".restartUnits = mkIf sonarr.enable ["bazarr.service"];
      "radarr/apikey".restartUnits = mkIf radarr.enable ["bazarr.service"];
    };
  };
}
