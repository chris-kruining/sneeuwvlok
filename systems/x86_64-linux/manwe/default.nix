{ pkgs, ...}: {
  imports = [
    ./disks.nix
    ./hardware.nix
  ];

  services.logrotate.checkConfig = false;

  environment.systemPackages = with pkgs; [ beyond-all-reason openrct2 claude-code ];

  # Resolves .local names, the installer among them (installer.local)
  services.avahi = {
    enable = true;
    nssmdns4 = true;
  };

  # Starts the user's services (herdr's server and core) at boot instead of at login, and keeps them after logging out
  users.users.chris.linger = true;

  # Wake on lan, its mac is 9c:6b:00:9f:54:f2
  networking.interfaces.enp12s0.wakeOnLan.enable = true;

  sneeuwvlok = {
    services.networking.ssh.enable = true;

    # Builds the dependencies of ulmo's pipelines, ulmo wakes it for that
    services.development.ci-deps.builderFor = ["ulmo"];

    # Local models, crush on orome codes with the first, home assistant talks with the second, Qwen4 is on trial
    services.development.llama-cpp = {
      enable = true;
      models = [
        "unsloth/Qwen3.6-35B-A3B-GGUF:UD-IQ4_XS"
        {
          # Dense, so all of it has to be in vram, the context makes up the rest
          model = "unsloth/Qwen3.8-27B-GGUF:UD-IQ4_XS";
          settings = {
            c = 32768;
            cache-type-k = "q8_0";
            cache-type-v = "q8_0";
          };
        }
        {
          # The experts and the 10.7 GiB n-gram table stay in ram, the gpu keeps the most used experts in its cache.
          # Not pinned, that would lock 27 of the 30 GiB
          model = "unsloth/Qwen4-35B-A3B-GGUF:UD-IQ4_XS";
          settings = {
            override-tensor = "per_layer_token_embd=CPU";
            cpu-moe = true;
            moe-cache-mib = 7168;
            # Only 10 of its 40 layers keep a kv cache, at q8_0 256k of context takes 3.2 GiB
            c = 262144;
            cache-type-k = "q8_0";
            cache-type-v = "q8_0";
          };
        }
      ];
      openFirewall = true;
    };

    # Wakes up after ulmo's nightly build, updates and goes back to sleep
    system.update = {
      enable = true;
      operation = "switch";
      wake = true;
    };

    hardware.has = {
      gpu.amd = true;
      bluetooth = true;
      audio = true;
    };

    boot.splash.enable = true;

    desktop.use = "plasma";

    application = {
      steam.enable = true;
    };

    editor = {
      nano.enable = true;
    };
  };

  services.displayManager.autoLogin = {
    enable = true;
    user = "chris";
  };

  system.stateVersion = "23.11";
}
