{
  config,
  lib,
  pkgs,
  namespace,
  ...
}: let
  inherit (lib) mkIf mkEnableOption mkOption types;

  cfg = config.${namespace}.services.development.comfyui;

  url = "http://localhost:${toString cfg.port}";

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
in {
  options.${namespace}.services.development.comfyui = {
    enable = mkEnableOption "ComfyUI on the (AMD) gpu, with comfyui-manager for models and custom nodes";

    port = mkOption {
      type = types.port;
      default = 8188;
      description = "The port ComfyUI listens on, on localhost";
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

    environment.systemPackages = [launcher];
  };
}
