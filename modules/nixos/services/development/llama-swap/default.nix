{
  config,
  lib,
  pkgs,
  namespace,
  ...
}: let
  inherit (lib) mkIf mkEnableOption mkOption types mapAttrs escapeShellArg;

  cfg = config.${namespace}.services.development.llama-swap;
  upstream = "http://${cfg.host}:${toString cfg.upstreamPort}";

  wake = pkgs.writeShellApplication {
    name = "llama-swap-wake";
    runtimeInputs = with pkgs; [curl wakeonlan coreutils];
    text = ''
      if ! curl --noproxy '*' --fail --silent --show-error --max-time 2 \
        --output /dev/null ${escapeShellArg "${upstream}/health"}; then
        echo ${escapeShellArg "Waking ${cfg.host} for inference"} >&2
        wakeonlan -i ${escapeShellArg cfg.broadcastAddress} ${escapeShellArg cfg.macAddress}
      fi

      # llama-swap owns this local process, not the remote llama-server.
      exec sleep infinity
    '';
  };
in {
  options.${namespace}.services.development.llama-swap = {
    enable = mkEnableOption "an OpenAI compatible endpoint that wakes a remote llama.cpp server on demand";

    host = mkOption {
      type = types.str;
      description = "The machine running llama.cpp, reachable from this machine";
    };

    upstreamPort = mkOption {
      type = types.port;
      default = 8080;
      description = "The port of the remote llama.cpp model router";
    };

    macAddress = mkOption {
      type = types.strMatching "([[:xdigit:]]{2}:){5}[[:xdigit:]]{2}";
      description = "The wired network adapter to wake with a magic packet";
    };

    broadcastAddress = mkOption {
      type = types.str;
      default = "255.255.255.255";
      description = "The IPv4 broadcast address used for Wake on LAN; the remote machine must be on the same broadcast domain";
    };

    models = mkOption {
      type = types.attrsOf types.ints.positive;
      default = {};
      description = "Model IDs advertised to clients, matching the presets on the remote llama.cpp router, with their tokens of context";
    };

    imageModels = mkOption {
      type = types.attrsOf types.port;
      default = {};
      description = ''
        Image models on the same remote machine, served by stable-diffusion.cpp, by the id clients ask for with the port
        that starts its server. Left out of `/v1/models`, which chat clients take for language models
      '';
    };

    port = mkOption {
      type = types.port;
      default = 5010;
      description = "The port of the client-facing api";
    };

    wakeTimeout = mkOption {
      type = types.ints.between 15 3600;
      default = 180;
      description = "Seconds to wait for the remote server's health endpoint after waking it";
    };

    openFirewall = mkOption {
      type = types.bool;
      default = false;
      description = "Listen on the network instead of only on this machine, for clients at home and over the vpn";
    };

    thinkingBudgets = mkOption {
      type = types.attrsOf types.ints.unsigned;
      default = {};
      example = {
        assist = 2000;
        voice = 0;
      };
      description = ''
        Variants of every model whose thinking is capped at this many tokens, asked for as `<model>:<name>`. After the
        cap the model is told to answer, so a request it can't work out still gets one before the client's max_tokens.
        At 0 the variant doesn't think at all
      '';
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.models != {};
        message = "${namespace}.services.development.llama-swap.models needs at least one model";
      }
    ];

    services.llama-swap = {
      enable = true;
      inherit (cfg) port openFirewall;
      listenAddress =
        if cfg.openFirewall
        then "0.0.0.0"
        else "127.0.0.1";

      settings = {
        healthCheckTimeout = cfg.wakeTimeout;
        # Lists the thinking variants too, so a client's model picker offers them
        includeAliasesInList = true;
        models =
          mapAttrs (model: context: {
            cmd = lib.getExe wake;
            proxy = upstream;
            checkEndpoint = "/health";
            useModelName = model;
            # Listed as the model's n_ctx, which clients like crush read their context window from
            capabilities.context = context;
            # Re-arm the wake check between bursts. This only stops the local sleep process;
            # model loading and VRAM idle unloading remain with the remote llama.cpp router.
            ttl = 1;

            # The same running model, llama.cpp takes the cap per request
            filters.setParamsByID = lib.mapAttrs' (name: budget:
              lib.nameValuePair "\${MODEL_ID}:${name}" (
                if budget == 0
                then {chat_template_kwargs.enable_thinking = false;}
                else {
                  thinking_budget_tokens = budget;
                  reasoning_budget_message = "Time is up, answer now in one or two sentences.";
                }
              ))
            cfg.thinkingBudgets;
          })
          cfg.models
          // mapAttrs (model: port: {
            cmd = lib.getExe wake;
            proxy = "http://${cfg.host}:${toString port}";
            # The first request on the port starts the server, which answers once the model is loaded
            checkEndpoint = "/";
            ttl = 1;
            unlisted = true;
          })
          cfg.imageModels;
      };
    };
  };
}
