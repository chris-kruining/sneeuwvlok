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

  bazarr = "http://127.0.0.1:${toString config.services.bazarr.settings.general.port}";

  # Bazarr keeps its languages and profiles in its database instead of config.yaml, they go in through its api
  subtitleLanguages = ["en" "nl"];
  subtitleProfile = {
    profileId = 1;
    name = "English, then Dutch";
    # Dutch is only looked for while there is no English
    cutoff = 1;
    items =
      lib.imap1 (id: language: {
        inherit id language;
        hi = "False";
        forced = "False";
        audio_exclude = "False";
        audio_only_include = "False";
      })
      subtitleLanguages;
    mustContain = [];
    mustNotContain = [];
    originalFormat = null;
    tag = null;
  };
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
          auth.apikey._secret = config.sops.secrets."bazarr/apikey".path;
          general = {
            port = 2050;
            use_sonarr = sonarr.enable;
            use_radarr = radarr.enable;

            # The ones that need no account
            enabled_providers = ["embeddedsubtitles" "gestdown" "tvsubtitles" "yifysubtitles"];

            serie_default_enabled = true;
            serie_default_profile = subtitleProfile.profileId;
            movie_default_enabled = true;
            movie_default_profile = subtitleProfile.profileId;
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

    # The default profile only applies to series and movies bazarr hasn't seen yet, those without a profile get it here
    systemd.services.bazarr-languages = {
      description = "Set bazarr's subtitle languages and give every series and movie without one the profile";
      after = ["bazarr.service"];
      requires = ["bazarr.service"];
      wantedBy = ["bazarr.service" "multi-user.target"];

      path = [pkgs.curl pkgs.jq];

      script = ''
        api() {
          curl --silent --show-error --fail --header "X-API-KEY: $(cat "$CREDENTIALS_DIRECTORY/bazarr")" "$@"
        }

        until api --output /dev/null "${bazarr}/api/system/status"; do
          if (( SECONDS > 300 )); then
            echo "bazarr did not become ready"
            exit 1
          fi
          sleep 2
        done

        api --output /dev/null \
          ${subtitleLanguages |> map (l: "--data-urlencode languages-enabled=${l}") |> lib.join " "} \
          --data-urlencode ${lib.escapeShellArg "languages-profiles=${builtins.toJSON [subtitleProfile]}"} \
          "${bazarr}/api/system/settings"

        assign() {
          local kind=$1 field=$2 param=$3
          args=()
          for item in $(api "${bazarr}/api/$kind?length=-1" | jq -r --arg field "$field" '.data[] | select(.profileId == null) | .[$field]'); do
            args+=(--data "$param=$item" --data "profileid=${toString subtitleProfile.profileId}")
          done
          if (( ''${#args[@]} )); then
            echo "giving $(( ''${#args[@]} / 4 )) $kind the profile"
            api --output /dev/null "''${args[@]}" "${bazarr}/api/$kind"
          fi
        }

        ${lib.optionalString sonarr.enable "assign series sonarrSeriesId seriesid"}
        ${lib.optionalString radarr.enable "assign movies radarrId radarrid"}
      '';

      serviceConfig = {
        Type = "oneshot";
        DynamicUser = true;
        LoadCredential = ["bazarr:${config.sops.secrets."bazarr/apikey".path}"];
      };
    };

    sops.secrets = {
      "bazarr/apikey".restartUnits = ["bazarr.service"];
      "sonarr/apikey".restartUnits = mkIf sonarr.enable ["bazarr.service"];
      "radarr/apikey".restartUnits = mkIf radarr.enable ["bazarr.service"];
    };
  };
}
