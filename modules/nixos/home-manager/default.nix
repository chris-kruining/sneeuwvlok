{ config, lib, pkgs, namespace, ... }:
let
  shells = lib.mapAttrs (_: home: home.${namespace}.defaults.shell) config.home-manager.users;
  uses = shell: lib.elem shell (lib.attrValues shells);
in
{
  config = {
    home-manager.backupFileExtension = "homeManagerBackup";
    # Plasma rewrites files like mimeapps.list as plain files, a second backup would otherwise fail the whole activation
    home-manager.overwriteBackup = true;

    users.users = lib.mapAttrs (_: shell: { shell = pkgs.${shell}; }) shells;

    programs.zsh.enable = lib.mkIf (uses "zsh") true;
    programs.fish.enable = lib.mkIf (uses "fish") true;
  };
}
