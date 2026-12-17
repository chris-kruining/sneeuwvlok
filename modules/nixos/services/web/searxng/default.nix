{
  config,
  lib,
  namespace,
  ...
}: let
  inherit (lib) mkIf mkEnableOption mkOption types concatStringsSep;

  cfg = config.${namespace}.services.web.searxng;
  units = ["searx-init.service" "searx.service"];

  # Only from home, on the LAN or through the VPN. The LAN has public IPv6 addresses from this prefix, so private ranges
  # alone would lock out every device at home that prefers IPv6
  allowedNetworks = ["private_ranges" "2a0d:6e00:1dc9::/48"];
in {
  options.${namespace}.services.web.searxng = {
    enable = mkEnableOption "SearXNG, a meta search engine for the local models to search the web with";

    domain = mkOption {
      type = types.str;
      default = "search.kruining.eu";
      description = "The domain caddy serves SearXNG at, for the home network and the vpn only";
    };

    port = mkOption {
      type = types.port;
      default = 5040;
      description = "The loopback port of SearXNG behind caddy";
    };
  };

  config = mkIf cfg.enable {
    # Its own domain, so its preference cookies don't mix with those of the other services on ulmo. Everyone outside the
    # allowed networks has the connection dropped before anything is proxied
    ${namespace}.services.networking.caddy.hosts.${cfg.domain} = ''
      @outside not remote_ip ${concatStringsSep " " allowedNetworks}
      abort @outside

      reverse_proxy http://127.0.0.1:${toString cfg.port}
    '';

    services.searx = {
      enable = true;
      environmentFile = config.sops.templates."searxng/secret.env".path;

      settings = {
        server = {
          bind_address = "127.0.0.1";
          inherit (cfg) port;
          base_url = "https://${cfg.domain}/";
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
