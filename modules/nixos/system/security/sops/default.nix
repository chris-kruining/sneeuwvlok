{ lib, pkgs, config, namespace, inputs, system, ... }:
let
  cfg = config.${namespace}.system.security.sops;

  machine = inputs.self + "/systems/${system}/${config.networking.hostName}";
  postQuantum = builtins.pathExists (machine + "/age_key.pub");
in
{
  imports = [
    inputs.sops-nix.nixosModules.sops
  ];

  options.${namespace}.system.security.sops = {};

  config = {
    # Only where there are secrets to look at
    environment.systemPackages = lib.mkIf (config.sops.secrets != {}) [ pkgs.sops ];

    sops = {
      defaultSopsFormat = "yaml";
      defaultSopsFile = machine + "/secrets.yml";

      # A machine with a post-quantum age key (age_key.pub next to its config) decrypts with that, `just machine
      # install` puts it in place from its secret age/key. The others with the age key of their ssh host key
      age = lib.mkIf postQuantum {
        keyFile = "/var/lib/sops-nix/key.txt";
        sshKeyPaths = [ ];
      };
      gnupg.sshKeyPaths = lib.mkIf postQuantum [ ];
    };
  };
}
