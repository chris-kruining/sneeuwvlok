{
  config,
  lib,
  pkgs,
  namespace,
  ...
}: let
  inherit (lib) mkEnableOption mkIf getExe;

  cfg = config.${namespace}.development.rust;
  toolchain = pkgs.fenix.stable.withComponents ["cargo" "clippy" "rust-src" "rustc" "rustfmt"];

  sweep = pkgs.writeShellApplication {
    name = "cargo-sweep-projects";
    runtimeInputs = [pkgs.cargo-sweep toolchain];
    text = ''
      cargo-sweep sweep --recursive --time 14 \
        "${config.home.homeDirectory}/private" \
        "${config.home.homeDirectory}/.herdr/worktrees"
    '';
  };
in {
  options.${namespace}.development.rust = {
    enable = mkEnableOption "Enable rust development tools";
  };

  config = mkIf cfg.enable {
    # Stable toolchain from the fenix overlay, projects pinning their own toolchain do that in their devshell
    home.packages = [
      toolchain
      pkgs.rust-analyzer
      pkgs.sccache
      pkgs.bacon
      pkgs.dioxus-cli
    ];

    programs.cargo = {
      enable = true;
      package = null;
      settings = {
        build.rustc-wrapper = getExe pkgs.sccache;
        profile.dev.package."*".debug = false;
      };
    };

    xdg.configFile."sccache/config".source = (pkgs.formats.toml {}).generate "sccache-config" {
      cache.disk = {
        dir = "${config.xdg.cacheHome}/sccache";
        size = 50 * 1024 * 1024 * 1024;
      };
    };

    systemd.user.services.cargo-sweep = {
      Unit.Description = "Remove build artifacts unused for two weeks from cargo target dirs";
      Service = {
        Type = "oneshot";
        ExecStart = getExe sweep;
        Nice = 19;
        IOSchedulingClass = "idle";
      };
    };
    systemd.user.timers.cargo-sweep = {
      Unit.Description = "Sweep cargo target dirs weekly";
      Timer = {
        OnCalendar = "weekly";
        Persistent = true;
      };
      Install.WantedBy = ["timers.target"];
    };
  };
}
