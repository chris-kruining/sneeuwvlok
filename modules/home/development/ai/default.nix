{
  inputs,
  config,
  osConfig ? {},
  lib,
  pkgs,
  namespace,
  ...
}: let
  inherit (lib) mkEnableOption mkIf mkOption types;

  cfg = config.${namespace}.development.ai;
  local = cfg.local;

  # My own skills, one folder each with a SKILL.md, the same format for claude code and copilot
  skills = ./skills;

  copilotSettings = pkgs.writeText "copilot-settings.json" (builtins.toJSON {
    model = "Menicon-Cloud-Services/MJ_Anthropic_API/claude-opus-5-5";
    allowedUrls = ["https://aws.amazon.com"];
    # Lets the agent start a fresh context itself once a task is done, so long sessions don't keep dragging the old one along
    contextManagementTools = true;
    # Subagents that don't need opus, explore already runs on a lightweight model by default
    subagents.agents = {
      research.model = "Menicon-Cloud-Services/MJ_Anthropic_API/claude-sonnet-5-5";
      general-purpose.model = "Menicon-Cloud-Services/MJ_Anthropic_API/claude-sonnet-5-5";
    };
  });

  penpot = inputs.self.nixosConfigurations.ulmo.config.${namespace}.services.development.penpot;
  llama-swap = inputs.self.nixosConfigurations.ulmo.config.${namespace}.services.development.llama-swap;
  penpotToken = osConfig.sops.secrets."penpot/mcp_token".path or null;
  penpotMcp = penpot.enable && penpotToken != null;
in {
  options.${namespace}.development.ai = {
    enable = mkEnableOption "AI coding assistants, claude code and copilot";

    local = {
      enable = mkEnableOption "crush, a coding agent on the local models of a llama.cpp server";

      host = mkOption {
        type = types.str;
        default = "ulmo";
        description = "The machine serving the models, ulmo's llama-swap wakes manwe for them. Its name resolves through the router at home and over the vpn";
      };

      port = mkOption {
        type = types.port;
        default = llama-swap.port;
        description = "The port of the OpenAI compatible api";
      };
    };
  };

  config = mkIf cfg.enable {
    home.packages = with pkgs; [
      github-copilot-cli

      # For claude code's typescript lsp plugin, rust-analyzer comes with the rust module
      typescript-language-server

      # Claude code reads pasted images through `wl-paste`, copilot has its own clipboard access
      wl-clipboard
    ];

    # Compact at half the context window instead of 0.8, every call resends the whole context so a smaller one is cheaper
    home.sessionVariables.COPILOT_BACKGROUND_COMPACTION_THRESHOLD = "0.5";

    programs.claude-code = {
      enable = true;
      inherit skills;

      # Penpot on ulmo, like crush's below. Claude code expands `${VAR}` in the url but runs no commands, so the wrapper
      # reads the key from the secret into the environment and the store only holds the reference
      package = mkIf penpotMcp (pkgs.symlinkJoin {
        name = "claude-code-wrapped-${pkgs.claude-code.version}";
        paths = [pkgs.claude-code];
        nativeBuildInputs = [pkgs.makeWrapper];
        postBuild = ''
          wrapProgram $out/bin/claude --run 'export PENPOT_MCP_TOKEN="$(cat ${penpotToken})"'
        '';
      });

      mcpServers = lib.optionalAttrs penpotMcp {
        # penpot = {
        #   type = "http";
        #   url = "https://${penpot.domain}/mcp/stream?userToken=\${PENPOT_MCP_TOKEN}";
        # };
      };

      # Claude code writes settings.json itself as well, so the declared settings are merged into it instead of linked
      mutableSettings = true;
      settings = {
        model = "opus";
        theme = "dark";
        switchModelsOnFlag = false;
        skipDangerousModePermissionPrompt = true;

        env = {
          CLAUDE_CODE_SCROLL_SPEED = "3";
          # Updates come with nix
          DISABLE_AUTOUPDATER = "1";
        };

        enabledPlugins = {
          "rust-analyzer-lsp@claude-plugins-official" = true;
          "typescript-lsp@claude-plugins-official" = true;
          "aws-core@claude-plugins-official" = true;
        };
      };
    };

    programs.crush = mkIf local.enable {
      enable = true;

      # Crush has no setting for yolo, only the flag. That flag only exists on the interactive command, subcommands like `run`
      # reject it (and `run` approves everything already), so the defaults are only added when no subcommand is given
      package = let
        defaultArgs = ["--yolo"];
      in
        pkgs.symlinkJoin {
          name = "crush-wrapped-${pkgs.crush.version}";
          paths = [pkgs.crush];
          postBuild = ''
            rm $out/bin/crush
            cat > $out/bin/crush <<'EOF'
            #!${pkgs.runtimeShell}
            if [ $# -eq 0 ] || [ "''${1#-}" != "$1" ]; then
              set -- ${lib.escapeShellArgs defaultArgs} "$@"
            fi
            exec ${lib.getExe pkgs.crush} "$@"
            EOF
            chmod +x $out/bin/crush
          '';
          inherit (pkgs.crush) meta;
        };

      settings = {
        providers.llamacpp = {
          name = "llama.cpp on ${local.host}";
          type = "llamacpp";
          base_url = "http://${local.host}:${toString local.port}/v1";
          # Lists the server's models, with their context size, every time crush starts
          discover_models = true;
        };

        options = {
          # Only the local models, crush would otherwise offer and update its catalog of hosted providers
          disable_default_providers = true;
          disable_provider_auto_update = true;
          disable_metrics = true;
          # Context about a repo belongs in its README or docs, where everyone finds it
          initialize_as = "docs/agents.md";
          attribution = {
            trailer_style = "co-authored-by";
            generated_with = false;
          };
        };

        lsp.nix.command = lib.getExe pkgs.nil;

        # Penpot on ulmo. The key is in the url, crush expands `$(…)` when it loads, so it is read from the secret and
        # stays out of the store. Ulmo hands penpot the same key, see its penpot module
        mcp = lib.optionalAttrs penpotMcp {
          # penpot = {
          #   type = "http";
          #   url = "https://${penpot.domain}/mcp/stream?userToken=$(cat ${penpotToken})";
          # };
        };
      };
    };

    # Every secret under claude/ the system declares (rules/<name>, knowledge/<project>/<name>) goes to ~/.claude as markdown.
    # Rules load in every session, knowledge is read when a rule points to it. Claude's own auto memory stays writable next to it
    home.file =
      {
        ".copilot/skills".source = skills;
      }
      # Copilot's mcp servers, when the system declares them. Read only, so `/mcp add` can't change them, they go in the secret
      // lib.optionalAttrs (osConfig.sops.secrets ? "copilot/mcp_config") {
        ".copilot/mcp-config.json".source = config.lib.file.mkOutOfStoreSymlink osConfig.sops.secrets."copilot/mcp_config".path;
      }
      // lib.mapAttrs' (name: secret: {
        name = ".claude/${lib.removePrefix "claude/" name}.md";
        value.source = config.lib.file.mkOutOfStoreSymlink secret.path;
      }) (lib.filterAttrs (name: _: lib.hasPrefix "claude/" name) (osConfig.sops.secrets or {}));

    # Copilot writes settings.json itself as well (`/model`), so like claude code the declared settings win and the rest stays
    home.activation.copilotSettings = inputs.home-manager.lib.hm.dag.entryAfter ["writeBoundary"] ''
      file="$HOME/.copilot/settings.json"
      run mkdir -p "$HOME/.copilot"
      if [ -e "$file" ]; then
        run ${pkgs.bash}/bin/bash -c '${lib.getExe pkgs.jq} -s ".[0] * .[1]" "$1" ${copilotSettings} > "$1.new" && mv "$1.new" "$1"' _ "$file"
      else
        run install -m644 ${copilotSettings} "$file"
      fi
    '';
  };
}
