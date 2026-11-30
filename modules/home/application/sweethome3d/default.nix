{ config, lib, pkgs, namespace, ... }:
let
  inherit (lib) mkIf mkEnableOption;

  cfg = config.${namespace}.application.sweethome3d;
in
{
  options.${namespace}.application.sweethome3d = {
    enable = mkEnableOption "enable sweet home 3d";
  };

  config = mkIf cfg.enable {
    home.packages = with pkgs; [ sweethome3d ];
  };
}
