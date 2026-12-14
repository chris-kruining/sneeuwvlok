{ inputs, config, lib, pkgs, namespace, ... }:
let
  inherit (lib) mkIf mkEnableOption;

  cfg = config.${namespace}.application.teamspeak;
in
{
  options.${namespace}.application.teamspeak = {
    enable = mkEnableOption "enable teamspeak";
  };

  config = mkIf cfg.enable {
    home.packages = with pkgs; [
      # teamspeak3 # removed from nixpkgs, it depended on the EOL qt5 webengine
      # nixpkgs' beta5.2 is no longer downloadable, teamspeak only keeps the latest pre-release. Once nixpkgs has
      # beta5.3 or newer, this can go
      (teamspeak6-client.overrideAttrs (finalAttrs: old: {
        version = "6.0.0-beta5.3";
        src = fetchurl {
          url = "https://files.teamspeak-services.com/pre_releases/client/${finalAttrs.version}/teamspeak-client.tar.xz";
          hash = "sha256-huSjPe8suSKbhvvaNLsRKYVfu76YcM6oIUGZFL83jTU=";
        };
      }))
    ];
  };
}
