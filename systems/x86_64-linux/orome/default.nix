{
  lib,
  pkgs,
  config,
  inputs,
  system,
  ...
}: let
  o365 = inputs.himmelblau.packages.${system}.o365;

  # The teams icon with the menicon logo as a badge, to tell it apart from the other teams account's launcher
  teamsMeniconIcon =
    pkgs.runCommand "o365-teams-menicon.png" {nativeBuildInputs = [pkgs.imagemagick];} ''
      magick ${o365}/share/icons/hicolor/256x256/apps/o365-teams.png -resize 256x256! \
        \( -size 256x256 xc:none -fill white -draw "circle 196,196 196,246" \) -composite \
        \( ${./menicon-logo.png} +repage -resize 88x88 \) -gravity none -geometry +152+152 -composite $out
    '';
in {
  imports = [
    ./disks.nix
    ./hardware.nix
    ./windows-f.nix
    ./menicon-cert.nix
  ];

  environment.systemPackages = with pkgs; [
    openspec

    # TODO: fabric (a dependency of azure-cli) is marked broken on nixos-unstable, bring it back when needed
    # (azure-cli.withExtensions [azure-cli.extensions.azure-devops])
    awscli2
    bicep
    opentofu
    dapr-cli
    gh

    (makeDesktopItem {
      name = "o365-menicon";
      startupWMClass = "o365-menicon";
      desktopName = "Microsoft Teams (Menicon)";
      comment = "Microsoft 365 Teams, signed in as the Menicon account";
      # teams-for-linux itself rather than o365's wrapper (the same, in intune mode): that one passes the options by
      # their old names, which teams-for-linux warns about on every start
      exec = lib.concatStringsSep " " [
        "${pkgs.teams-for-linux}/bin/teams-for-linux"
        "--auth.intune.enabled=true"
        "--user-data-dir=${config.users.users.chris.home}/.config/o365-profiles/menicon"
        "--window.class=o365-menicon"
        "--app.url=https://teams.microsoft.com/"
        "--app.title=\"Teams Menicon\""
        "--tray.icon=${teamsMeniconIcon}"
        "--tray.enabled=true"
        "--window.closeOnCross=false"
      ];
      icon = "${teamsMeniconIcon}";
      categories = ["Office"];
    })
  ];

  # The laserjet, and whatever else is around, without drivers: cups and sane find them on the network (ipp everywhere, escl)
  services.printing.enable = true;
  services.avahi = {
    enable = true;
    nssmdns4 = true;
  };
  hardware.sane = {
    enable = true;
    extraBackends = [pkgs.sane-airscan];
  };
  users.users.chris.extraGroups = ["scanner" "lp"];

  # Helium's extensions, from the web store on its first start and still removable. Their settings and the open tabs come over from windows, see the readme
  programs.chromium.extraOpts.ExtensionSettings = lib.genAttrs [
    "hlepfoohegkhhmjieoechaddaejaokhf" # Refined GitHub
    "idgpnmonknjnojddfkpgkljpfnnfcklj" # ModHeader
    "kmcfjchnmmaeeagadbhoofajiopoceel" # Solid Devtools
    "mnjggcdmjocbbbhaepdhchncahnbgone" # SponsorBlock
    "nngceckbapebfimnlniiiahkandclblb" # Bitwarden
  ] (_: {
    installation_mode = "normal_installed";
    update_url = "https://clients2.google.com/service/update2/crx";
  });

  # The only one of them with managed storage: bitwarden straight to my own vault
  programs.chromium.extraOpts."3rdparty".extensions.nngceckbapebfimnlniiiahkandclblb.environment.base = "https://vault.kruining.eu";

  # Set with `just vars set orome users/chris/password_hash "$(mkpasswd)"` before installing. It is the password the user
  # gets when it is created, `passwd` changes it after that (mutable users)
  users.users.chris.hashedPasswordFile = config.sops.secrets."users/chris/password_hash".path;

  sops.secrets = {
    "users/chris/password_hash".neededForUsers = true;

    # DBeaver's connections, converted from pgadmin. The home config puts them in place once, after that dbeaver owns them
    "dbeaver/data_sources".owner = "chris";
    "dbeaver/credentials".owner = "chris";

    # The aws profiles and sso session, in secrets because they name menicon's accounts. The home config links it to ~/.aws/config
    "aws/config".owner = "chris";

    # The user token of penpot's mcp server, the ai module puts it in crush's config
    "penpot/mcp_token".owner = "chris";

    # Copilot's mcp servers, in secrets because they name menicon's azure devops organization. The ai module links it to
    # ~/.copilot/mcp-config.json
    "copilot/mcp_config".owner = "chris";
  }
  # What claude code knows about me and my work, the ai module links these into ~/.claude. They name clients and their accounts
  // lib.genAttrs (map (name: "claude/${name}") [
    "rules/about_me"
    "rules/working_with_me"
    "rules/projects"
    "rules/repo_sneeuwvlok"
    "rules/repo_streamarr"
    "rules/repo_uup"
    "rules/repo_other"
    "knowledge/menicon/aws"
    "knowledge/menicon/bpm_mcs_stacks"
    "knowledge/menicon/ecs_cost_audit"
    "knowledge/menicon/region_cost_audit"
    "knowledge/menicon/mua_repos"
    "knowledge/menicon/platform_vision"
    "knowledge/amarth/overview"
    "knowledge/streamarr/revival"
  ]) (_: {owner = "chris";});

  # The host key is put in place by the install (see the readme), sops decrypts with it even without sshd running
  sops.age.sshKeyPaths = ["/etc/ssh/ssh_host_ed25519_key"];

  # Firmware updates for the thinkpad through LVFS
  services.fwupd.enable = true;

  # English, with dutch dates, units, paper and money
  i18n = {
    defaultLocale = "en_US.UTF-8";
    extraLocaleSettings = {
      LC_TIME = "nl_NL.UTF-8";
      LC_MEASUREMENT = "nl_NL.UTF-8";
      LC_PAPER = "nl_NL.UTF-8";
      LC_MONETARY = "nl_NL.UTF-8";
    };
  };
  services.xserver.xkb.layout = "us";

  # No swap partition, compressed swap in memory keeps big builds from running out of it
  zramSwap.enable = true;

  # Docks and other thunderbolt devices have to be authorized, bolt does that and plasma has a page for it
  services.hardware.bolt.enable = true;

  # NetworkManager does dhcp. Facter turns it on for the usb ethernet adapter it saw while installing, and dhcpcd then
  # holds up network-online for 30s whenever that adapter isn't plugged in, and with it himmelblau and the login screen
  networking.dhcpcd.enable = false;

  sneeuwvlok = {
    hardware.has = {
      bluetooth = true;
      audio = true;
      fingerprint = true;
    };

    hardware.keyboard.voyager.enable = true;

    boot.secureBoot = true;
    boot.splash.enable = true;

    desktop = {
      use = "plasma";
      hyprland.enable = false;
    };

    system.update = {
      enable = true;
      notify = true;
    };

    services = {
      networking.ssh.enable = true;
      virtualisation.podman.enable = true;

      development.herdr-core = {
        enable = true;
        user = "chris";
      };

      networking.awsvpnclient.enable = true;

      networking.wireguard.tunnels.thuis = {
        enable = true;
        address = "192.168.2.3/32";
      };

      authentication.himmelblau = {
        enable = true;
        domains = ["4dotnet.nl"];
        userMap.chris = "c.kruining@4dotnet.nl";
      };
    };

    application = {
      steam.enable = true;
      bitwarden.enable = true;
    };

    editor = {
      nano.enable = true;
    };
  };

  system.stateVersion = "26.11";
}
