{
  config,
  lib,
  pkgs,
  namespace,
  ...
}: let
  inherit (lib) mkIf mkEnableOption mkOption types singleton listToAttrs nameValuePair;

  cfg = config.${namespace}.services.development.llama-cpp;

  # One section per model, named after the model, which is also the name clients ask the router for.
  # llama.cpp downloads a model into its cache the first time it is asked for
  presets = pkgs.writeText "llama-cpp-models.ini" (lib.generators.toINIWithGlobalSection {} {
    globalSection.version = 1;
    sections =
      {
        "*" = {
          # The cpu's integrated gpu shows up as a second device, it would only slow the model down
          device = cfg.device;
          c = cfg.contextSize;
          # Leaves out the vision part, it costs vram and coding doesn't need it
          no-mmproj = true;
          # Gives the vram back, to games for example, while nothing asks for the model
          sleep-idle-seconds = cfg.idleSeconds;
        };
      }
      // listToAttrs (map (m: nameValuePair m.model ({hf-repo = m.model;} // m.settings)) cfg.models);
  });

  # llama.cpp renames a preset that has a quantization tag: the tag is uppercased and only its last `-` or `.` part
  # stays, so `repo:UD-IQ4_XS` is served as `repo:IQ4_XS` (canonical_tag in common/preset.cpp)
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

    openFirewall = mkOption {
      type = types.bool;
      default = false;
      description = "Listen on the network instead of only on this machine, for the other machines at home and over the vpn";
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

    services.llama-cpp = {
      enable = true;
      inherit (cfg) openFirewall;
      package = withQwen4 (
        if cfg.backend == "rocm"
        then
          pkgs.llama-cpp.override {
            rocmSupport = true;
            rocmGpuTargets = config.${namespace}.hardware.rocm.targets;
          }
        else pkgs.llama-cpp-vulkan
      );

      settings = {
        host =
          if cfg.openFirewall
          then "0.0.0.0"
          else "127.0.0.1";
        inherit (cfg) port;
        models-preset = presets;
        # Two models don't fit in the vram together
        models-max = 1;
      };
    };

    systemd.services.llama-cpp.serviceConfig = {
      # For the gpu's render nodes, and for /proc/meminfo, which llama.cpp reads to fit a model in memory
      SupplementaryGroups = ["render"];
      ProcSubset = lib.mkForce "all";
    };
  };
}
