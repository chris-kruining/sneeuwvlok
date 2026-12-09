{ config, lib, pkgs, namespace, ... }: 
let
  inherit (lib) mkDefault;

  cfg = config.${namespace}.system.networking;
in 
{
  options.${namespace}.system.networking = {};

  config = {
    systemd.services.NetworkManager-wait-online.enable = false;

    networking = {
      enableIPv6 = true;
      useDHCP = mkDefault true;

      firewall.enable = true;

      networkmanager = {
        enable = true;
        wifi.backend = "wpa_supplicant";

        settings.connectivity = {
          uri = "http://nmcheck.gnome.org/check_network_status.txt";
          response = "NetworkManager is online";
          interval = 300;
        };
      };
    };
  };
}
