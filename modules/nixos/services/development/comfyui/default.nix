{
  config,
  lib,
  pkgs,
  namespace,
  ...
}: let
  inherit (lib) mkIf mkEnableOption mkOption types concatMapStringsSep escapeShellArg;

  cfg = config.${namespace}.services.development.comfyui;

  url = "http://localhost:${toString cfg.port}";
  dir = config.services.comfyui.dataDir;

  python = pkgs.python3.override {
    packageOverrides = self: super: {
      torch = super.torch.override {
        triton = self.triton-no-cuda;
        rocmSupport = true;
        cudaSupport = false;
      };
    };
  };

  launcher = pkgs.makeDesktopItem {
    name = "comfyui";
    desktopName = "ComfyUI";
    comment = "Generate images with diffusion models";
    exec = "xdg-open ${url}";
    icon = "applications-graphics";
    categories = ["Graphics"];
  };

  model = types.submodule {
    options = {
      directory = mkOption {
        type = types.strMatching "[A-Za-z0-9_-]+";
        example = "diffusion_models";
        description = "The directory below models/ it goes in, the one the template lists it in";
      };

      url = mkOption {
        type = types.str;
        description = "Where to download it, pinned to a revision. The file keeps its name";
      };

      sha256 = mkOption {
        type = types.strMatching "[[:xdigit:]]{64}";
        description = "Its sha256, as Hugging Face lists it for the file";
      };
    };
  };

  path = m: "${dir}/models/${m.directory}/${baseNameOf m.url}";

  download = pkgs.writeShellApplication {
    name = "comfyui-models";
    runtimeInputs = with pkgs; [curl coreutils];
    text = concatMapStringsSep "\n" (m: ''
      if [ ! -e ${escapeShellArg (path m)} ]; then
        mkdir -p ${escapeShellArg "${dir}/models/${m.directory}"}
        curl --fail --location --retry 10 --retry-all-errors --retry-delay 15 --continue-at - --output ${escapeShellArg "${path m}.part"} ${escapeShellArg m.url}
        echo ${escapeShellArg "${m.sha256}  ${path m}.part"} | sha256sum --check --quiet
        mv ${escapeShellArg "${path m}.part"} ${escapeShellArg (path m)}
      fi
    '')
    cfg.models;
  };
in {
  options.${namespace}.services.development.comfyui = {
    enable = mkEnableOption "ComfyUI on the (AMD) gpu, with comfyui-manager for models and custom nodes";

    port = mkOption {
      type = types.port;
      default = 8188;
      description = "The port ComfyUI listens on, on localhost";
    };

    models = mkOption {
      type = types.listOf model;
      default = [];
      description = ''
        Models downloaded into ComfyUI's models directory, instead of fetched into the store, where every host's build
        and the cache would carry the weights. Models installed from the ui stay
      '';
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = config.${namespace}.hardware.rocm.targets != [];
        message = "${namespace}.services.development.comfyui needs a gpu ROCm supports";
      }
    ];

    services.comfyui = {
      enable = true;
      package = pkgs.comfyui.override {python3 = python;};
      inherit (cfg) port;
      extraPackages = ps: [ps.comfyui-manager];
      extraArgs = [
        "--enable-manager"
        "--disable-smart-memory"
      ];
    };

    systemd.services.comfyui-models = mkIf (cfg.models != []) {
      description = "Download ComfyUI's models";
      wantedBy = ["multi-user.target"];
      wants = ["network-online.target"];
      after = ["network-online.target"];

      serviceConfig = {
        Type = "exec";
        ExecStart = lib.getExe download;
        Restart = "on-failure";
        RestartSec = "1min";
        User = "comfyui";
        Group = "comfyui";
        StateDirectory = "comfyui";
        StateDirectoryMode = "700";
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        NoNewPrivileges = true;
      };
    };

    environment.systemPackages = [launcher];
  };
}
