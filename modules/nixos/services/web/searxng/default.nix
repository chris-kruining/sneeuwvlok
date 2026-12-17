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
      description = "The port SearXNG listens on";
    };

    openFirewall = mkOption {
      type = types.bool;
      default = false;
      description = "Listen on the network instead of only on this machine, for clients at home and over the vpn";
    };
  };

  config = mkIf cfg.enable {
    networking.firewall.allowedTCPPorts = mkIf cfg.openFirewall [cfg.port];

    services.searx = {
      enable = true;
      environmentFile = config.sops.templates."searxng/secret.env".path;

      settings = {
        server = {
          bind_address =
            if cfg.openFirewall
            then "0.0.0.0"
            else "127.0.0.1";
          inherit (cfg) port;
          secret_key = "$SEARXNG_SECRET_KEY";
          # Only reachable from home and the vpn, the limiter is for bots on the internet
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
