{ lib, namespace, config, ... }:
let
  inherit (lib) mkIf mkMerge mkOption mkEnableOption mkDefault filter toLower hasAttr concatStringsSep;
  inherit (lib.types) listOf str;

  cfg = config.${namespace}.hardware.has.gpu;

  # The ROCm target (gfx architecture) of each AMD GPU this repo knows, matched on the PCI device id from the
  # nixos-facter report. The kernel reports a GPU's target as `gfx_target_version` in
  # /sys/class/kfd/kfd/topology/nodes/*/properties. `null` for GPUs nixpkgs' ROCm isn't built for
  targets = {
    # Navi 48, the RX 9070 (XT)
    "7550" = "gfx1201";
    # Granite Ridge, the integrated GPU of the Ryzen 9000 series, gfx1036
    "13c0" = null;
    # Van Gogh, the Steam Deck's APU, gfx1033
    "163f" = null;
  };

  gpus = filter (card: card.vendor.hex or null == "1002") (config.hardware.facter.report.hardware.graphics_card or []);
  ids = map (gpu: toLower gpu.device.hex) gpus;
  unknown = filter (id: !hasAttr id targets) ids;
in
{
  options.${namespace}.hardware = {
    has.gpu.amd = mkEnableOption "Enable AMD gpu configuration";

    rocm.targets = mkOption {
      type = listOf str;
      readOnly = true;
      description = "The ROCm targets of the machine's AMD GPUs, detected from its nixos-facter report. Empty without one ROCm supports.";
    };
  };

  config = mkMerge [
    {
      ${namespace}.hardware.rocm.targets = filter (target: target != null) (map (id: targets.${id} or null) ids);

      assertions = [
        {
          assertion = unknown == [];
          message = "The AMD GPU with PCI device id ${concatStringsSep ", " unknown} is not known, add its ROCm target to modules/nixos/hardware/gpu/amd.";
        }
      ];
    }

    (mkIf cfg.amd {
      # `amdgpu` is the X11 driver for AMD cards. It is commented out because it
      # only affects X11 sessions, and the AMD machines run Wayland desktops with
      # `services.xserver.enable = false`, so setting it changes nothing.
      # Re-enable it if one of them ever runs an X11 session.
      # services.xserver.videoDrivers = [ "amdgpu" ];

      hardware = {
        graphics = {
          enable = true;
        };

        amdgpu = {
          initrd.enable = mkDefault true;
        };
      };
    })
  ];
}
