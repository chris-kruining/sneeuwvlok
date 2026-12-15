{ inputs, config, lib, pkgs, namespace, osConfig ? {}, ... }:
let
  inherit (lib) mkIf mkEnableOption getExe;

  cfg = config.${namespace}.application.herdr;
  core = osConfig.${namespace}.services.development.herdr-core or { enable = false; };
  themes = config.${namespace}.themes;
  t = themes.token;

  # The app writes settings.json itself too (zoom, theme), so these are merged into it rather than linked
  appSettings = pkgs.writeText "herdr-app-settings.json" (builtins.toJSON ({
    telemetry = false;
  } // lib.optionalAttrs themes.enable {
    theme = "sneeuwvlok";
  }));
in
{
  options.${namespace}.application.herdr = {
    enable = mkEnableOption ''
      herdr's desktop app. It runs on herdr-core, not on the TUI's server, so it doesn't see the TUI's sessions
    '';
  };

  config = mkIf cfg.enable {
    assertions = [{
      assertion = core.enable && core.user == config.snowfallorg.user.name;
      message = "herdr's app needs herdr-core, enable ${namespace}.services.development.herdr-core for ${config.snowfallorg.user.name}";
    }];

    home.packages = [ pkgs.herdr-desktop ];

    # It picks up changes live. Without `colors` it derives the panels' own from the terminal colours
    ${namespace}.themes.targets.herdr = {
      path = ".config/herdr-app/themes/sneeuwvlok.json";
      text = builtins.toJSON {
        background = t "background";
        foreground = t "foreground";
        selection = t "accent-container";
        cursor = t "accent";
        ansi = map t [
          "surface" "red" "green" "yellow" "blue" "magenta" "cyan" "foreground-dim"
          "outline" "red" "green" "yellow" "blue" "magenta" "cyan" "foreground"
        ];
        colors = lib.mapAttrs (_: t) {
          background = "background";
          canvas = "background";
          chrome = "surface";
          surface = "surface";
          popover = "surface-high";
          raised = "surface-high";
          hover = "surface-high";
          selected = "accent-container";
          selection = "accent-container";
          border = "surface-high";
          input = "outline";
          foreground = "foreground";
          muted = "foreground-dim";
          dim = "outline";
          accent = "accent";
          accent_foreground = "on-accent";
          solid = "accent";
          solid_foreground = "on-accent";
          ring = "accent";
          working = "yellow";
          blocked = "red";
          done = "green";
          idle = "outline";
          unknown = "outline";
        };
      };
    };

    # The app applies changes to it live
    home.activation.herdrAppSettings = inputs.home-manager.lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      file="${config.xdg.configHome}/herdr-app/settings.json"
      run mkdir -p "$(dirname "$file")"
      if [ -e "$file" ]; then
        run ${pkgs.bash}/bin/bash -c '${getExe pkgs.jq} -s ".[0] * .[1]" "$1" ${appSettings} > "$1.new" && mv "$1.new" "$1"' _ "$file"
      else
        run install -m644 ${appSettings} "$file"
      fi
    '';
  };
}
