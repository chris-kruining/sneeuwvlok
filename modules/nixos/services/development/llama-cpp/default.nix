{
  config,
  lib,
  pkgs,
  namespace,
  ...
}: let
  inherit (lib) mkIf mkEnableOption mkOption types singleton listToAttrs nameValuePair mapAttrs' concatMapStrings escapeShellArgs getExe' optionals;

  cfg = config.${namespace}.services.development.llama-cpp;

  package = withQwen4 (
    if cfg.backend == "rocm"
    then
      pkgs.llama-cpp.override {
        rocmSupport = true;
        rocmGpuTargets = config.${namespace}.hardware.rocm.targets;
      }
    else pkgs.llama-cpp-vulkan
  );

  # llama.cpp downloads a model into its cache the first time it is asked for
  arguments = m:
    {
      hf-repo = m.model;
      # The cpu's integrated gpu shows up as a second device, it would only slow the model down
      device = cfg.device;
      c = cfg.contextSize;
      # Leaves out the vision part, it costs vram and coding doesn't need it
      no-mmproj = true;
    }
    // m.settings;

  command = m:
    escapeShellArgs ([(getExe' package "llama-server") "--host" "127.0.0.1"]
      ++ lib.concatLists (lib.mapAttrsToList (name: value: let
        option =
          if builtins.stringLength name > 1
          then "--${name}"
          else "-${name}";
      in
        if value == true
        then [option]
        else optionals (value != false) [option (toString value)])
      (arguments m)))
    + " --port \${PORT}";

  # The ids llama.cpp's router served the models under, which clients know them by: the quantization tag is
  # uppercased and only its last `-` or `.` part stays, so `repo:UD-IQ4_XS` is `repo:IQ4_XS` (canonical_tag in
  # common/preset.cpp)
  model = types.submodule {
    options = {
      model = mkOption {
        type = types.str;
        description = "The model, as Hugging Face `<repo>:<quantization>`";
      };

      settings = mkOption {
        type = types.attrsOf (types.oneOf [types.bool types.int types.float types.str]);
        default = {};
        example = {
          c = 32768;
          cache-type-k = "q8_0";
        };
        description = "llama-server arguments for this model only, by their long name without dashes, over the shared ones";
      };
    };
  };

  # Qwen4 needs 1.1.1, nixos-unstable is still on 1.1.0. Once it catches up the override is a no-op and can go
  withQwen4 = package:
    if lib.versionAtLeast package.version "1.1.1"
    then package
    else
      package.overrideAttrs {
        version = "1.1.1";
        src = pkgs.fetchFromGitHub {
          owner = "ggml-org";
          repo = "llama.cpp";
          tag = "v1.1.1";
          hash = "sha256-TbaztJwADE4M3BsdAQ/tz44UuzHWDRU6uWZWInzjgLw=";
        };
        npmRoot = "ui/apps/chat";
        npmDepsHash = "sha256-ogXf1Ay3TnCLbkMcXVHdZhxL3PzJdlMT+RyXpcy/Qrw=";
      };

  servedName = model: let
    parts = builtins.match "(.*):([^:]*)" model;
    tag = builtins.elemAt parts 1;
    last = builtins.match ".*[-.]([A-Za-z0-9_]+)" tag;
  in
    if parts == null
    then model
    else "${builtins.head parts}:${lib.toUpper (
      if last == null
      then tag
      else builtins.head last
    )}";
in {
  options.${namespace}.services.development.llama-cpp = {
    enable = mkEnableOption "a llama.cpp server for local models, with an OpenAI compatible api";

    models = mkOption {
      type = types.coercedTo types.str singleton (types.listOf (types.coercedTo types.str (m: {model = m;}) model));
      default = [];
      example = [
        "unsloth/Qwen3.6-35B-A3B-GGUF:UD-IQ4_XS"
        {
          model = "unsloth/Qwen3.8-27B-GGUF:UD-IQ4_XS";
          settings.c = 32768;
        }
      ];
      description = ''
        Models to serve, as Hugging Face `<repo>:<quantization>`, or with their own settings. Each is downloaded the first time it is asked for
        and loaded on demand, one at a time. The first one is the default for clients
      '';
    };

    servedModels = mkOption {
      type = types.attrsOf types.ints.positive;
      default = listToAttrs (map (m: nameValuePair (servedName m.model) (m.settings.c or cfg.contextSize)) cfg.models);
      readOnly = true;
      description = "The ids clients ask the server for, `models` as llama.cpp names them, with their tokens of context";
    };

    backend = mkOption {
      type = types.enum ["rocm" "vulkan"];
      default = "rocm";
      description = "How llama.cpp uses the (AMD) gpu";
    };

    device = mkOption {
      type = types.str;
      default =
        if cfg.backend == "rocm"
        then "ROCm0"
        else "Vulkan0";
      description = "The gpu to run on, `llama-server --list-devices` shows them";
    };

    port = mkOption {
      type = types.port;
      default = 8080;
      description = "The port of the api";
    };

    contextSize = mkOption {
      type = types.ints.positive;
      default = 65536;
      description = "Tokens of context per model, coding agents want 64k or more";
    };

    idleSeconds = mkOption {
      type = types.ints.positive;
      default = 600;
      description = "Seconds without requests after which a model leaves the gpu";
    };

    clients = mkOption {
      type = types.listOf types.str;
      default = [];
      example = ["192.168.1.3"];
      description = ''
        The IPv4 addresses of the other machines allowed to reach the api, besides this machine itself. Meant for the one
        machine that wakes this one, a client talking to it directly would skip waking it
      '';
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
        assertion = cfg.models != [];
        message = "${namespace}.services.development.llama-cpp.models needs at least one model";
      }
      {
        assertion = cfg.backend != "rocm" || config.${namespace}.hardware.rocm.targets != [];
        message = "${namespace}.services.development.llama-cpp's rocm backend needs a gpu ROCm supports, use the vulkan backend";
      }
    ];

    # llama-swap runs one model at a time, two don't fit in the vram together. Other modules add theirs, like
    # stable-diffusion-cpp's image model, and get the gpu the same way
    services.llama-swap = {
      enable = true;
      inherit (cfg) port;
      listenAddress =
        if cfg.clients != []
        then "0.0.0.0"
        else "127.0.0.1";

      settings = {
        # Loading a model from disk, the first request for one also downloads it
        healthCheckTimeout = 600;
        models = listToAttrs (map (m:
          nameValuePair (servedName m.model) {
            cmd = command m;
            ttl = cfg.idleSeconds;

            # The same running model, llama.cpp takes the cap per request
            filters.setParamsByID = mapAttrs' (name: budget:
              nameValuePair "\${MODEL_ID}:${name}" (
                if budget == 0
                then {chat_template_kwargs.enable_thinking = false;}
                else {
                  thinking_budget_tokens = budget;
                  reasoning_budget_message = "Time is up, answer now in one or two sentences.";
                }
              ))
            cfg.thinkingBudgets;
          })
        cfg.models);
      };
    };

    networking.firewall.extraCommands = concatMapStrings (client: ''
      iptables -A nixos-fw -p tcp -s ${client} --dport ${toString cfg.port} -j nixos-fw-accept
    '') cfg.clients;

    systemd.services.llama-swap = {
      # Where llama.cpp's own service kept the models, so they aren't downloaded again
      environment.LLAMA_CACHE = lib.mkForce "/var/cache/llama-cpp";
      serviceConfig = {
        CacheDirectory = lib.mkForce "llama-cpp";
        # For the gpu's render nodes, and for /proc/meminfo, which llama.cpp reads to fit a model in memory
        SupplementaryGroups = ["render"];
        ProcSubset = lib.mkForce "all";
      };
    };
  };
}