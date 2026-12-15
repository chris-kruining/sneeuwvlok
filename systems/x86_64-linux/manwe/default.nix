{ pkgs, inputs, ...}: let
  proxy = inputs.self.nixosConfigurations.ulmo.config.sneeuwvlok.services.development.llama-swap;
in {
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
      # Only ulmo, which wakes manwe for every request (a fixed address on the udm)
      clients = ["192.168.1.3"];
      thinkingBudgets = {
        # Hatrix's event extraction, home assistant's replies are 3000 tokens at most, this leaves a third of them
        # for the answer
        assist = 2000;
        # Home assistant's voice agent, a spoken reply can't wait for the model to think first
        voice = 0;
      };
    };

    services.development.stable-diffusion-cpp = {
      enable = true;
      name = "qwen-image";
      # Qwen-Image-2.1's turbo variant, 8 steps without cfg instead of about 20 with it, so an image takes a fifth of the time
      files = {
        diffusionModel = {
          url = "https://huggingface.co/unsloth/Qwen-Image-2.1-Turbo-GGUF/resolve/bd53e520a64472adaff780da0b2f2d7eb1605e30/qwen-image-2.1-turbo-Q8_0.gguf";
          sha256 = "399d2ddc3636f36456e2f5bfa57187da4e38721bc046430317f42a9eab5b1712";
        };
        textEncoder = {
          url = "https://huggingface.co/Qwen/Qwen3-VL-8B-Instruct-GGUF/resolve/f982a07559d4a2f6c8744d840bf6fccab30eea96/Qwen3VL-8B-Instruct-Q4_K_M.gguf";
          sha256 = "67d1659bfe71b89d50b45a4ad1a9e5b997e5bb16ce5da66a6a6167abd569e9e2";
        };
        vae = {
          url = "https://huggingface.co/Comfy-Org/Qwen-Image-2.1/resolve/aacf31a6d48e707f352ecba714cee0680da3479b/vae/qwen_image_2.1_vae_bf16.safetensors";
          sha256 = "bb21f7473051e1ac368515dd3f2e15cd44d7a11748ee8823e1ddca3e4876b7c9";
        };
      };
      settings = {
        sigmas = "qwen-image-2.1-turbo";
        steps = 8;
        cfg-scale = 1.0;
        sampling-method = "euler";
      };
      # Ulmo's llama-swap passes on the host header its clients used
      hosts = map (name: "${name}:${toString proxy.port}") ["ulmo" "ulmo.arda"];
    };

    services.development.comfyui.enable = true;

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
