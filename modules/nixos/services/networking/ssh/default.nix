{ config, lib, namespace, inputs, system, ... }:
let
  inherit (lib.modules) mkIf mkMerge;
  inherit (lib.options) mkEnableOption mkOption;
  inherit (lib.types) listOf str;
  inherit (lib.attrsets) genAttrs attrNames mapAttrs mapAttrs' nameValuePair filterAttrs;
  inherit (lib.strings) concatStringsSep;

  cfg = config.${namespace}.services.networking.ssh;

  # Every machine whose public host key is in the repo, next to its config
  machines = inputs.self + "/systems/${system}";
  withKey = key: filterAttrs (name: type: type == "directory" && builtins.pathExists (machines + "/${name}/${key}")) (builtins.readDir machines);
  hostKeys = withKey "ssh_host_ed25519_key.pub";
  # Post-quantum (ML-DSA-44 + Ed25519) host keys, ssh prefers them for these machines over the ed25519 one
  mldsaHostKeys = withKey "ssh_host_mldsa44_ed25519_key.pub";
in
{
  options.${namespace}.services.networking.ssh = {
    enable = mkEnableOption "enable ssh";

    authorizedKeys = mkOption {
      type = listOf str;
      default = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICE+TFkjJ8p8fMOddvg/waKAjKJ6DRvvouj1MdXc1Taj chris"
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFAK6RfBqzocUK/BpsLlmqYLeLM+5JQy/pimqi2bWzTn chris@phone"
      ];
      description = ''
        Public keys that may log in on every machine, as root and as each user snowfall creates.
        Adding or revoking a device is a change here and a rebuild.
      '';
    };
  };

  config = mkMerge [
    {
      # So `ssh <machine>` trusts the machine without asking, on every machine
      programs.ssh.knownHosts = mapAttrs (name: _: {
        publicKeyFile = machines + "/${name}/ssh_host_ed25519_key.pub";
      }) hostKeys // mapAttrs' (name: _: nameValuePair "${name}-mldsa44" {
        hostNames = [ name ];
        publicKeyFile = machines + "/${name}/ssh_host_mldsa44_ed25519_key.pub";
      }) mldsaHostKeys;

      # Among the known keys of a host ssh picks by its default order, which has ed25519 before ML-DSA
      programs.ssh.extraConfig = lib.mkIf (mldsaHostKeys != { }) ''
        Host ${concatStringsSep " " (attrNames mldsaHostKeys)}
          HostKeyAlgorithms ^ssh-mldsa44-ed25519
      '';
    }

    (mkIf cfg.enable {
      services.openssh = {
        enable = true;
        openFirewall = true;
        ports = [ 22 ];
        settings = {
          PasswordAuthentication = false;
          KbdInteractiveAuthentication = false;
          AllowUsers = [ "chris" "root" ];
          UseDns = true;
          UsePAM = true;
          PermitRootLogin = "prohibit-password";
          PermitEmptyPasswords = "no";
        };
      };

      users.users = genAttrs ([ "root" ] ++ attrNames config.snowfallorg.users) (_: {
        openssh.authorizedKeys.keys = cfg.authorizedKeys;
      });
    })
  ];
}
