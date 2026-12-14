{
  config,
  lib,
  pkgs,
  namespace,
  ...
}: let
  inherit (lib) mkIf mkEnableOption mkOption types attrValues mapAttrsToList concatMapStringsSep escapeShellArg escapeShellArgs getExe optional optionals;

  cfg = config.${namespace}.services.development.stable-diffusion-cpp;
  llama-cpp = config.${namespace}.services.development.llama-cpp;

  user = "stable-diffusion-cpp";
  dir = "/var/lib/${user}";
  internal = "http://127.0.0.1:${toString cfg.internalPort}";

  # Against dns rebinding the server refuses a host header that's a name other than localhost, unless it's one of these
  hosts =
    optionals cfg.openFirewall (map (name: "${name}:${toString cfg.port}") [config.networking.hostName "${config.networking.hostName}.arda"])
    ++ cfg.hosts;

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
        (attrValues cfg.files)}

      # The weights of a model that was swapped out
      find ${dir} -maxdepth 1 -type f ${concatMapStringsSep " " (f: "! -name ${escapeShellArg (baseNameOf f.url)} ! -name ${escapeShellArg "${baseNameOf f.url}.part"}") (attrValues cfg.files)} -delete
    '';
  };

  # The model leaves llama.cpp's vram before this one is loaded, the two don't fit together
  unloadLlamaCpp = pkgs.writeShellApplication {
    name = "stable-diffusion-cpp-unload-llama-cpp";
    runtimeInputs = with pkgs; [curl jq];
    text = ''
      curl --fail --silent --show-error http://127.0.0.1:${toString llama-cpp.port}/models \
        | jq --raw-output '.data[] | select(.status.value == "loaded") | .id' \
        | while read -r model; do
            jq --null-input --arg model "$model" '{model: $model}' \
              | curl --fail --silent --show-error --output /dev/null --json @- http://127.0.0.1:${toString llama-cpp.port}/models/unload
          done
    '';
  };

  args =
    [
      "--listen-ip"
      "127.0.0.1"
      "--listen-port"
      (toString cfg.internalPort)
      "--diffusion-model"
      (path cfg.files.diffusionModel)
      "--llm"
      (path cfg.files.textEncoder)
      "--vae"
      (path cfg.files.vae)
      # Each part of the model is on the gpu only while it runs, the vram is free between images
      "--offload-to-cpu"
    ]
    ++ optionals (hosts != []) ["--cors-origins" (concatMapStringsSep "," (host: "http://${host}") hosts)]
    ++ lib.concatLists (mapAttrsToList (name: value:
      if value == true
      then ["--${name}"]
      else optionals (value != false) ["--${name}" (toString value)])
    cfg.settings);
in {
  options.${namespace}.services.development.stable-diffusion-cpp = {
    enable = mkEnableOption "a stable-diffusion.cpp server for a local image model, with an OpenAI compatible api, started on demand";

    name = mkOption {
      type = types.str;
      description = "The id clients ask for the image model by";
    };

    files = {
      diffusionModel = mkOption {
        type = file;
        description = "The diffusion model, as GGUF or safetensors";
      };

      textEncoder = mkOption {
        type = file;
        description = "The language model the diffusion model is conditioned on";
      };

      vae = mkOption {
        type = file;
        description = "The VAE matching the diffusion model";
      };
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

    backend = mkOption {
      type = types.enum ["rocm" "vulkan"];
      default = "rocm";
      description = "How stable-diffusion.cpp uses the (AMD) gpu";
    };

    port = mkOption {
      type = types.port;
      default = 8081;
      description = "The port of the api, the first request on it starts the server";
    };

    internalPort = mkOption {
      type = types.port;
      default = 8082;
      description = "The loopback port of the server itself";
    };

    idleSeconds = mkOption {
      type = types.ints.positive;
      default = 600;
      description = "Seconds without requests after which the server stops and gives the model's memory back";
    };

    openFirewall = mkOption {
      type = types.bool;
      default = false;
      description = "Listen on the network instead of only on this machine, for the other machines at home and over the vpn";
    };

    hosts = mkOption {
      type = types.listOf types.str;
      default = [];
      example = ["ulmo:5010"];
      description = ''
        Other names, with their port, the server is asked for by. Ip addresses, localhost and this machine's own names
        always work. A proxy that passes on its clients' host header, like llama-swap, needs the names it's reached by
      '';
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.backend != "rocm" || config.${namespace}.hardware.rocm.targets != [];
        message = "${namespace}.services.development.stable-diffusion-cpp's rocm backend needs a gpu ROCm supports, use the vulkan backend";
      }
    ];

    networking.firewall.allowedTCPPorts = optional cfg.openFirewall cfg.port;

    systemd = {
      services = {
        stable-diffusion-cpp-download = {
          description = "Download the weights of stable-diffusion.cpp's model";
          wantedBy = ["multi-user.target"];
          wants = ["network-online.target"];
          after = ["network-online.target"];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = getExe download;
            # 13 GiB on the first run
            TimeoutStartSec = "2h";
            User = user;
            DynamicUser = true;
            StateDirectory = user;
          };
        };

        stable-diffusion-cpp = {
          description = "stable-diffusion.cpp server";
          requires = ["stable-diffusion-cpp-download.service"];
          after = ["stable-diffusion-cpp-download.service"] ++ optional llama-cpp.enable "llama-cpp.service";
          # Started by the proxy's socket and stopped with it
          unitConfig.StopWhenUnneeded = true;
          serviceConfig = {
            ExecStartPre = optional llama-cpp.enable "-${getExe unloadLlamaCpp}";
            ExecStart = "${package}/bin/sd-server ${escapeShellArgs args}";
            # It loads the model before it listens, so listening means ready
            ExecStartPost = "${pkgs.writeShellScript "stable-diffusion-cpp-ready" ''
              until ${getExe pkgs.curl} --silent --output /dev/null ${internal}/; do
                sleep 1
              done
            ''}";
            TimeoutStartSec = "5min";
            User = user;
            DynamicUser = true;
            StateDirectory = user;
            # For the gpu's render nodes
            SupplementaryGroups = ["render"];
          };
        };

        stable-diffusion-cpp-proxy = {
          description = "Start stable-diffusion.cpp on the first request and stop it after idling";
          requires = ["stable-diffusion-cpp.service" "stable-diffusion-cpp-proxy.socket"];
          after = ["stable-diffusion-cpp.service" "stable-diffusion-cpp-proxy.socket"];
          serviceConfig = {
            ExecStart = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd --exit-idle-time=${toString cfg.idleSeconds}s 127.0.0.1:${toString cfg.internalPort}";
            DynamicUser = true;
          };
        };
      };

      sockets.stable-diffusion-cpp-proxy = {
        wantedBy = ["sockets.target"];
        listenStreams = [
          (
            if cfg.openFirewall
            then toString cfg.port
            else "127.0.0.1:${toString cfg.port}"
          )
        ];
      };
    };
  };
}
