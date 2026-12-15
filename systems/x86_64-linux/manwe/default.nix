{ lib, pkgs, inputs, ...}: let
  proxy = inputs.self.nixosConfigurations.ulmo.config.sneeuwvlok.services.development.llama-swap;

  hf = repo: rev: file: "https://huggingface.co/${repo}/resolve/${rev}/${file}";

  fluxVae = {
    directory = "vae";
    url = hf "Comfy-Org/Z-Image-Turbo" "6fc90a3b1b653e935a0d175e260736de25b84df5" "split_files/vae/ae.safetensors";
    sha256 = "afc8e28272cd15db3919bacdb6918ce9c1ed22e96cb12c4d5ed0fba823529e38";
  };

  zImageTurbo = [
    {
      directory = "diffusion_models";
      url = hf "Comfy-Org/Z-Image-Turbo" "6fc90a3b1b653e935a0d175e260736de25b84df5" "split_files/diffusion_models/z_image_turbo_bf16.safetensors";
      sha256 = "2407613050b809ffdff18a4ac99af83ea6b95443ecebdf80e064a79c825574a6";
    }
    {
      directory = "text_encoders";
      url = hf "Comfy-Org/Z-Image-Turbo" "6fc90a3b1b653e935a0d175e260736de25b84df5" "split_files/text_encoders/qwen_3_4b.safetensors";
      sha256 = "6c671498573ac2f7a5501502ccce8d2b08ea6ca2f661c458e708f36b36edfc5a";
    }
    fluxVae
  ];

  qwenImageCannyControlnet = [
    {
      directory = "diffusion_models";
      url = hf "Comfy-Org/Qwen-Image" "1f12b17be14c89b026c51a91d67c32f84bb047bc" "split_files/diffusion_models/qwen_image_fp8_e4m3fn.safetensors";
      sha256 = "98763a127701eb6fb59096f7742cb3aa7d64ed510b9f4e882d8351f8176e3ce3";
    }
    {
      directory = "text_encoders";
      url = hf "Comfy-Org/Qwen-Image" "1f12b17be14c89b026c51a91d67c32f84bb047bc" "split_files/text_encoders/qwen_2.5_vl_7b_fp8_scaled.safetensors";
      sha256 = "cb5636d852a0ea6a9075ab1bef496c0db7aef13c02350571e388aea959c5c0b4";
    }
    {
      directory = "vae";
      url = hf "Comfy-Org/Qwen-Image" "1f12b17be14c89b026c51a91d67c32f84bb047bc" "split_files/vae/qwen_image_vae.safetensors";
      sha256 = "a70580f0213e67967ee9c95f05bb400e8fb08307e017a924bf3441223e023d1f";
    }
    {
      directory = "loras";
      url = hf "lightx2v/Qwen-Image-Lightning" "d468c534b360e0754c6bf9e38ed49e1e09cd2e2a" "Qwen-Image-Lightning-4steps-V1.0.safetensors";
      sha256 = "9526e90d71c4290392feeccf3c2172cb77ab3a489f1faeb956637f97acb4c8b1";
    }
    {
      directory = "model_patches";
      url = hf "Comfy-Org/Qwen-Image-DiffSynth-ControlNets" "5ad28a1b22cd0d947b59226c4b569d293eb695ef" "split_files/model_patches/qwen_image_canny_diffsynth_controlnet.safetensors";
      sha256 = "16f54f5c3c84cb213eba98d304e7486816a39b2891715c662024f40192093429";
    }
  ];

  fluxDev = [
    {
      directory = "diffusion_models";
      url = hf "Comfy-Org/Flux-1-Dev" "10cf201a3d49f7ff4de84d6a97d6a32cdfa8cb86" "flux1-dev.safetensors";
      sha256 = "4610115bb0c89560703c892c59ac2742fa821e60ef5871b33493ba544683abd7";
    }
    {
      directory = "text_encoders";
      url = hf "comfyanonymous/flux_text_encoders" "6af2a98e3f615bdfa612fbd85da93d1ed5f69ef5" "clip_l.safetensors";
      sha256 = "660c6f5b1abae9dc498ac2d21e1347d2abdb0cf6c0c0c8576cd796491d9a6cdd";
    }
    {
      directory = "text_encoders";
      url = hf "comfyanonymous/flux_text_encoders" "6af2a98e3f615bdfa612fbd85da93d1ed5f69ef5" "t5xxl_fp16.safetensors";
      sha256 = "6e480b09fae049a72d2a8c5fbccb8d3e92febeb233bbe9dfe7256958a9167635";
    }
    fluxVae
  ];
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

    # The app on orome and the phone list manwe after `hc machine add chris@manwe` (in the app: add machine)
    services.development.herdr-core = {
      enable = true;
      user = "chris";
      boot = true;
    };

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
        {
          model = "bartowski/TheDrummer_Orion-26B-A4B-v1.1-GGUF:Q5_K_M";
          settings = {
            reasoning-budget = 0;
            cpu-moe = true;
            moe-cache-mib = 7168;
            c = 32768;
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
      models.qwen-image = {
        # Qwen-Image-2.1's turbo variant, 8 steps without cfg instead of about 20 with it, so an image takes a fifth of the time
        files = {
          diffusion-model = {
            url = "https://huggingface.co/unsloth/Qwen-Image-2.1-Turbo-GGUF/resolve/bd53e520a64472adaff780da0b2f2d7eb1605e30/qwen-image-2.1-turbo-Q8_0.gguf";
            sha256 = "399d2ddc3636f36456e2f5bfa57187da4e38721bc046430317f42a9eab5b1712";
          };
          llm = {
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
      };

      models.chroma = {
        files = {
          diffusion-model = {
            url = hf "silveroxides/Chroma1-HD-GGUF" "d3b77bf4eb5b84c0b50e9a1e83f6e8074ed85f82" "Chroma1-HD-Q8_0.gguf";
            sha256 = "8c8d66177bfc584573dd21584399ebc1f00bde60acbbc48ac3cc8f58f10c6094";
          };
          t5xxl = {
            url = hf "city96/t5-v1_1-xxl-encoder-gguf" "005a6ea51a7d0b84d677b3e633bb52a8c85a83d9" "t5-v1_1-xxl-encoder-Q8_0.gguf";
            sha256 = "9ec60f6028534b7fe5af439fcb535d75a68592a9ca3fcdeb175ef89e3ee99825";
          };
          vae = {inherit (fluxVae) url sha256;};
        };
        settings = {
          model-args = "chroma_use_dit_mask=false";
          steps = 28;
          cfg-scale = 4.0;
          sampling-method = "euler";
        };
      };

      models.noobai = {
        files = {
          model = {
            url = hf "Laxhar/noobai-XL-1.1" "814a274af2b8097c0828819d561ec74c7d0c6cea" "NoobAI-XL-v1.1.safetensors";
            sha256 = "6681e8e4b134c81f16533acedb0d406d7e5e366e1624b4105178c64d00b05d51";
          };
          vae = {
            url = hf "madebyollin/sdxl-vae-fp16-fix" "207b116dae70ace3637169f1ddd2434b91b3a8cd" "sdxl_vae.safetensors";
            sha256 = "235745af8d86bf4a4c1b5b4f529868b37019a10f7c0b2e79ad0abca3a22bc6e1";
          };
        };
        settings = {
          negative-prompt = "worst quality, old, early, low quality, lowres, signature, username, logo, bad hands, mutated hands";
          steps = 28;
          cfg-scale = 5.5;
          sampling-method = "euler_a";
        };
      };

      # Ulmo's llama-swap passes on the host header its clients used
      hosts = map (name: "${name}:${toString proxy.port}") ["ulmo" "ulmo.arda"];
    };

    services.development.comfyui = {
      enable = true;
      models = lib.unique (zImageTurbo ++ qwenImageCannyControlnet ++ fluxDev);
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
