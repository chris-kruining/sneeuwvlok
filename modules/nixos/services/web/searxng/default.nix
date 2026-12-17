{
  config,
  lib,
  namespace,
  ...
}: let
  inherit (lib) mkIf mkEnableOption mkOption types;

  cfg = config.${namespace}.services.web.searxng;
  units = ["searx-init.service" "searx.service"];
in {
  options.${namespace}.services.web.searxng = {
    enable = mkEnableOption "SearXNG, a meta search engine for the local models to search the web with";

    port = mkOption {
      type = types.port;
      default = 5040;
      description = "The loopback port SearXNG listens on";
    };
  };

  config = mkIf cfg.enable {
    services.searx = {
      enable = true;
      environmentFile = config.sops.templates."searxng/secret.env".path;

      settings = {
        server = {
          bind_address = "127.0.0.1";
          inherit (cfg) port;
          base_url = "http://127.0.0.1:${toString cfg.port}/";
          secret_key = "$SEARXNG_SECRET_KEY";
          # Only reachable from this machine, the limiter is for bots on the internet
          limiter = false;
          image_proxy = false;
        };

        # Open WebUI asks for json, SearXNG only serves html unless told otherwise
        search.formats = ["html" "json"];
      };
    };

    sops = {
      secrets."searxng/secret_key".restartUnits = units;

      templates."searxng/secret.env" = {
        restartUnits = units;
        content = ''
          SEARXNG_SECRET_KEY=${config.sops.placeholder."searxng/secret_key"}
        '';
      };
    };
  };
}
