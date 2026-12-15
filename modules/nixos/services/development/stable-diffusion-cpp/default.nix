{
  config,
  lib,
  pkgs,
  namespace,
  ...
}: let
  inherit (lib) mkIf mkEnableOption mkOption types attrValues mapAttrs mapAttrsToList concatMap concatMapStringsSep escapeShellArg escapeShellArgs getExe optionals unique;

  cfg = config.${namespace}.services.development.stable-diffusion-cpp;
  llama-cpp = config.${namespace}.services.development.llama-cpp;

  # The dynamic user llama-swap runs the server as, which owns the weights too
  user = "llama-swap";
  dir = "/var/lib/stable-diffusion-cpp";

  file = types.submodule {
    options = {
      url = mkOption {
        type = types.str;
        description = "Where to download it, pinned to a revision";
      };

      sha256 = mkOption {
        type = types.strMatching "[[:xdigit:]]{64}";
        description = "Its sha256, as Hugging Face lists it for the file";
      };
    };
  };

  path = f: "${dir}/${baseNameOf f.url}";

  allFiles = unique (concatMap (m: attrValues m.files) (attrValues cfg.models));

  flags = settings:
    lib.concatLists (mapAttrsToList (name: value:
      if value == true
      then ["--${name}"]
      else optionals (value != false) ["--${name}" (toString value)])
    settings);

  model = types.submodule {
    options = {
      files = mkOption {
        type = types.attrsOf file;
        example = {
          diffusion-model = {
            url = "https://huggingface.co/silveroxides/Chroma1-HD-GGUF/resolve/<rev>/Chroma1-HD-Q8_0.gguf";
            sha256 = "<sha256>";
          };
        };
        description = "The model's weights, by the sd-server option that takes them: model, diffusion-model, llm, t5xxl, vae";
      };

      settings = mkOption {
        type = types.attrsOf (types.oneOf [types.bool types.int types.float types.str]);
        default = {};
        example = {
          steps = 8;
          cfg-scale = 1.0;
          sampling-method = "euler";
        };
        description = "sd-server arguments by their long name without dashes, the generation defaults among them";
      };
    };
  };

  package =
    if cfg.backend == "rocm"
    then
      pkgs.stable-diffusion-cpp.override {
        rocmSupport = true;
        rocmGpuTargets = config.${namespace}.hardware.rocm.targets;
      }
    else pkgs.stable-diffusion-cpp.override {vulkanSupport = true;};

  # Downloaded here instead of fetched into the store, where every host's build and the cache would carry the weights
  download = pkgs.writeShellApplication {
    name = "stable-diffusion-cpp-download";
    runtimeInputs = with pkgs; [curl coreutils findutils];
    text = ''
      ${concatMapStringsSep "\n" (f: ''
          if [ ! -e ${escapeShellArg (path f)} ]; then
            curl --fail --location --retry 10 --retry-all-errors --retry-delay 15 --continue-at - --output ${escapeShellArg "${path f}.part"} ${escapeShellArg f.url}
            echo ${escapeShellArg "${f.sha256}  ${path f}.part"} | sha256sum --check --quiet
            mv ${escapeShellArg "${path f}.part"} ${escapeShellArg (path f)}
          fi
        '')
        allFiles}

      # The weights of a model that was swapped out
      find ${dir} -maxdepth 1 -type f ${concatMapStringsSep " " (f: "! -name ${escapeShellArg (baseNameOf f.url)} ! -name ${escapeShellArg "${baseNameOf f.url}.part"}") allFiles} -delete
    '';
  };

  args = m:
    [
      (lib.getExe' package "sd-server")
      "--listen-ip"
      "127.0.0.1"
      # Each part of the model is on the gpu only while it runs
      "--offload-to-cpu"
    ]
    ++ lib.concatLists (mapAttrsToList (option: f: ["--${option}" (path f)]) m.files)
    # Against dns rebinding the server refuses a host header that's a name other than localhost, unless it's one of these
    ++ optionals (cfg.hosts != []) ["--cors-origins" (concatMapStringsSep "," (host: "http://${host}") cfg.hosts)]
    ++ flags m.settings;
in {
  options.${namespace}.services.development.stable-diffusion-cpp = {
    enable = mkEnableOption "stable-diffusion.cpp servers for local image models, with an OpenAI compatible api, started on demand";

    models = mkOption {
      type = types.attrsOf model;
      default = {};
      description = "The image models, by the id clients ask for them by";
    };

    backend = mkOption {
      type = types.enum ["rocm" "vulkan"];
      default = "rocm";
      description = "How stable-diffusion.cpp uses the (AMD) gpu";
    };

    idleSeconds = mkOption {
      type = types.ints.positive;
      default = 1;
      description = ''
        Seconds without requests after which the server stops and gives the model's memory back. A chat model is asked
        for right after an image, keeping it longer only holds on to memory
      '';
    };

    hosts = mkOption {
      type = types.listOf types.str;
      default = [];
      example = ["ulmo:5010"];
      description = ''
        Names, with their port, the server is asked for by. Ip addresses and localhost always work. llama-swap passes on
        its clients' host header, so this needs the names it's reached by, also those of a llama-swap in front of it
      '';
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = llama-cpp.enable;
        message = "${namespace}.services.development.stable-diffusion-cpp shares the gpu with llama-cpp, through its llama-swap";
      }
      {
        assertion = cfg.models != {} && lib.all (m: m.files ? diffusion-model || m.files ? model) (attrValues cfg.models);
        message = "${namespace}.services.development.stable-diffusion-cpp.models needs at least one model, each with a diffusion-model or a full model";
      }
      {
        assertion = cfg.backend != "rocm" || config.${namespace}.hardware.rocm.targets != [];
        message = "${namespace}.services.development.stable-diffusion-cpp's rocm backend needs a gpu ROCm supports, use the vulkan backend";
      }
    ];

    services.llama-swap.settings.models = mapAttrs (_: m: {
      cmd = "${escapeShellArgs (args m)} --listen-port \${PORT}";
      # It loads the model before it listens, so answering means ready
      checkEndpoint = "/";
      ttl = cfg.idleSeconds;
    }) cfg.models;

    systemd.services = {
      stable-diffusion-cpp-download = {
        description = "Download the weights of stable-diffusion.cpp's models";
        wantedBy = ["multi-user.target"];
        wants = ["network-online.target"];
        after = ["network-online.target"];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = getExe download;
          # 27 GiB on the first run
          TimeoutStartSec = "2h";
          User = user;
          DynamicUser = true;
          StateDirectory = baseNameOf dir;
        };
      };

      llama-swap = {
        requires = ["stable-diffusion-cpp-download.service"];
        after = ["stable-diffusion-cpp-download.service"];
        serviceConfig.StateDirectory = baseNameOf dir;
      };
    };
  };
}
