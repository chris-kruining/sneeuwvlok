{osConfig, ...}: {
  home.stateVersion = osConfig.system.stateVersion;

  programs.git = {
    settings.user = {
      name = "Chris Kruining";
      email = "chris@kruining.eu";
    };
  };

  sneeuwvlok = {
    defaults = {
      shell = "zsh";
      terminal = "ghostty";
      browser = "zen";
      editor = "zed";
    };

    shell = {
      corePkgs.enable = true;

      # Always running, also while orome is off. orome's TUI attaches with `herdr --remote chris@manwe`,
      # the app on orome and the phone list manwe after `hc machine add chris@manwe` (in the app: add machine)
      toolset.herdr = {
        enable = true;
        server.enable = true;
        core.enable = true;
      };
    };

    themes.enable = true;

    development = {
      rust.enable = true;
      javascript.enable = true;
      dotnet.enable = true;
      ai = {
        enable = true;
        local = {
          enable = true;
          host = "localhost";
          inherit (osConfig.sneeuwvlok.services.development.llama-cpp) port;
        };
      };
    };

    application = {
      battle_net.enable = true;
      bitwarden.enable = true;
      brickforge.enable = true;
      discord.enable = true;
      haruna.enable = true;
      sweethome3d.enable = true;
      ladybird.enable = true;
      matrix.enable = true;
      obs.enable = true;
      onlyoffice.enable = true;
      signal.enable = true;
      steam.enable = true;
      studio.enable = true;
      teamspeak.enable = true;
      thunderbird.enable = true;
      zen.enable = true;
    };

    shell.zsh.enable = true;
    terminal.ghostty.enable = true;

    editor = {
      zed.enable = true;
      nvim.enable = true;
      nano.enable = true;
    };
  };
}
