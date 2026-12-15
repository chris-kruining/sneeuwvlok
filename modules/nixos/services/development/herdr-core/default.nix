{
  inputs,
  config,
  lib,
  pkgs,
  namespace,
  ...
}: let
  inherit (lib) mkIf mkEnableOption mkOption types getExe getExe';

  cfg = config.${namespace}.services.development.herdr-core;
  shell = config.home-manager.users.${cfg.user}.${namespace}.defaults.shell;

  peers = lib.filterAttrs (name: other: let
    o = other.config.${namespace}.services.development.herdr-core;
  in
    name != config.networking.hostName && o.enable && o.user == cfg.user)
  inputs.self.nixosConfigurations;

  addMachines = pkgs.writeShellScript "herdr-core-machines" ''
    known=$(${getExe' pkgs.herdr-core "hc"} machine ls --json | ${getExe pkgs.jq} -r '.machines[].name')
    status=0
    for machine in ${lib.escapeShellArgs cfg.machines}; do
      if ! ${getExe pkgs.gnugrep} -qx "$machine" <<< "$known"; then
        ${getExe' pkgs.herdr-core "hc"} machine add --name "$machine" ${lib.escapeShellArg cfg.user}@"$machine" || status=1
      fi
    done
    exit $status
  '';
in {
  options.${namespace}.services.development.herdr-core = {
    enable = mkEnableOption ''
      herdr-core (its CLI is hc) as a service. The app and phone of other machines show its terminals
      after `hc machine add <user>@<machine>`
    '';

    user = mkOption {
      type = types.str;
      description = "The user it runs for";
    };

    boot = mkEnableOption "herdr-core from boot instead of with the graphical session";

    machines = mkOption {
      type = types.listOf types.str;
      default = lib.attrNames peers;
      defaultText = "the other machines that run herdr-core for the same user";
      description = "Machines to add, over ssh as the user. Ones added by hand stay";
    };
  };

  config = mkIf cfg.enable {
    environment.systemPackages = [pkgs.herdr-core];

    users.users.${cfg.user}.linger = mkIf cfg.boot true;

    # Otherwise hc and the app start it themselves, inside whatever started them. Its terminals run in their own
    # hc-hold-* units, so restarting it (a switch) keeps them running. hc turns on linger itself when it's off
    systemd.user.services.herdr-core = {
      description = "Herdr core";
      unitConfig.ConditionUser = cfg.user;
      after = lib.optional (!cfg.boot) "graphical-session.target";
      wantedBy = [
        (
          if cfg.boot
          then "default.target"
          else "graphical-session.target"
        )
      ];
      environment = {
        SHELL = getExe pkgs.${shell};
        PATH = lib.mkForce null;
      };
      serviceConfig = {
        Type = "exec";
        ExecStart = "${getExe' pkgs.herdr-core "herdr-core"} serve";
        Restart = "on-failure";
      };
    };

    systemd.user.services.herdr-core-machines = mkIf (cfg.machines != []) {
      description = "Add the other machines to herdr-core";
      unitConfig = {
        ConditionUser = cfg.user;
        StartLimitIntervalSec = 0;
      };
      after = ["herdr-core.service"];
      wantedBy = ["herdr-core.service"];
      restartTriggers = [addMachines];
      environment.PATH = lib.mkForce null;
      serviceConfig = {
        Type = "oneshot";
        ExecStart = addMachines;
        Restart = "on-failure";
        RestartSec = "5min";
      };
    };
  };
}
