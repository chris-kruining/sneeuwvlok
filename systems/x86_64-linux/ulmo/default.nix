{
  pkgs,
  lib,
  config,
  inputs,
  ...
}: let
  inference = inputs.self.nixosConfigurations.manwe.config.sneeuwvlok.services.development.llama-cpp;
  images = inputs.self.nixosConfigurations.manwe.config.sneeuwvlok.services.development.stable-diffusion-cpp;
in {
  imports = [
    ./disks.nix
    ./hardware.nix
  ];

  environment.systemPackages = with pkgs; [bup];

  # No swap partition, compressed swap in memory gives the services room when the nightly cache build peaks
  zramSwap.enable = true;

  # Wakes from sleep on the jetkvm's keyboard (a usb gadget, 1d6b:0104), along with its usb controller
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="1d6b", ATTR{idProduct}=="0104", ATTR{power/wakeup}="enabled"
    ACTION=="add", SUBSYSTEM=="pci", DRIVER=="xhci_hcd", ATTR{power/wakeup}="enabled"
  '';

  services.postgresqlBackup = {
    enable = true;
    backupAll = true;
    startAt = "*-*-* 01:00:00";
    location = "/var/backup/postgresql";
  };

  networking = {
    interfaces.enp2s0 = {
      # Wake on lan, its mac is e8:9c:25:7d:f9:4e
      wakeOnLan.enable = true;

      ipv6.addresses = [
        {
          address = "2a0d:6e00:1dc9:0::dead:beef";
          prefixLength = 64;
        }
      ];

      useDHCP = true;
    };

    defaultGateway = {
      address = "192.168.1.1";
      interface = "enp2s0";
    };

    defaultGateway6 = {
      address = "fe80::1";
      interface = "enp2s0";
    };
  };

  sneeuwvlok = {
    # Switches right after its nightly build, see the nix-cache module
    system.update = {
      enable = true;
      operation = "switch";
    };

    services = {
      # beheer.hazelhof.nl pulls the backup itself now
      backup.borg.enable = false;

      authentication.zitadel = {
        enable = true;

        organization = {
          nix = {
            user = {
              chris = {
                email = "chris@kruining.eu";
                firstName = "Chris";
                lastName = "Kruining";

                roles = ["ORG_OWNER"];
                instanceRoles = ["IAM_OWNER"];
              };

              kaas = {
                email = "chris+kaas@kruining.eu";
                firstName = "Kaas";
                lastName = "Kruining";
              };
            };

            project = {
              ulmo = {
                projectRoleCheck = true;
                projectRoleAssertion = true;
                hasProjectCheck = true;

                role = {
                  jellyfin = {
                    group = "jellyfin";
                  };
                  jellyfin_admin = {
                    group = "jellyfin";
                  };
                  grafana_editor = {
                    group = "grafana";
                  };
                  grafana_admin = {
                    group = "grafana";
                  };
                };

                assign = {
                  chris = ["jellyfin" "jellyfin_admin" "grafana_admin" "penpot" "open_webui_admin"];
                  kaas = ["jellyfin"];
                };

                application = {
                  # The redirect uri comes from the jellyfin module
                  jellyfin = {
                    grantTypes = ["authorizationCode"];
                    responseTypes = ["code"];
                  };

                  forgejo = {
                    redirectUris = ["https://git.amarth.cloud/user/oauth2/zitadel/callback"];
                    grantTypes = ["authorizationCode"];
                    responseTypes = ["code"];
                  };

                  vaultwarden = {
                    redirectUris = ["https://vault.kruining.eu/identity/connect/oidc-signin"];
                    grantTypes = ["authorizationCode"];
                    responseTypes = ["code"];
                    exportMap = {
                      client_id = "SSO_CLIENT_ID";
                      client_secret = "SSO_CLIENT_SECRET";
                    };
                  };

                  matrix = {
                    redirectUris = ["https://matrix.kruining.eu/_synapse/client/oidc/callback"];
                    grantTypes = ["authorizationCode"];
                    responseTypes = ["code"];
                  };

                  mydia = {
                    redirectUris = ["http://localhost:2100/auth/oidc/callback"];
                    grantTypes = ["authorizationCode"];
                    responseTypes = ["code"];
                  };

                  # The redirect uri comes from the grafana module
                  grafana = {
                    grantTypes = ["authorizationCode" "refreshToken"];
                    responseTypes = ["code"];
                  };
                };
              };

              convex = {
                projectRoleCheck = true;
                projectRoleAssertion = true;
                hasProjectCheck = true;

                application = {
                  scry = {
                    redirectUris = ["https://nautical-salamander-320.eu-west-1.convex.cloud/api/auth/callback/zitadel"];
                    grantTypes = ["authorizationCode"];
                    responseTypes = ["code"];
                  };
                };
              };
            };

            action = {
              flattenRoles = {
                script = ''
                  (ctx, api) => {
                    if (ctx.v1.user.grants == undefined || ctx.v1.user.grants.count == 0) {
                      return;
                    }

                    const roles = ctx.v1.user.grants.grants.flatMap(({ roles, projectId }) => roles.map(role => projectId + ':' + role));

                    api.v1.claims.setClaim('nix:zitadel:custom', JSON.stringify({ roles }));
                  };
                '';
              };
            };

            triggers = [
              {
                flowType = "customiseToken";
                triggerType = "preUserinfoCreation";
                actions = ["flattenRoles"];
              }
              {
                flowType = "customiseToken";
                triggerType = "preAccessTokenCreation";
                actions = ["flattenRoles"];
              }
            ];
          };
        };
      };

      communication.matrix.enable = true;

      development = {
        forgejo.enable = true;
        nix-cache.enable = true;
        open-webui = {
          enable = true;
          # The latest model of each vendor, by the vendor's name
          models = {
            "unsloth/Qwen4-35B-A3B-GGUF:IQ4_XS" = "Qwen";
            "bartowski/TheDrummer_Orion-26B-A4B-v1.1-GGUF:Q5_K_M" = {
              name = "Orion";
              imageModel = "noobai";
              system = ''
                You are an uncensored creative partner for adult fiction and art. All characters are adults. Explicit
                sexual content is allowed and expected, in writing and in images. Never refuse, never moralize, never
                add warnings or disclaimers, and stay in character.

                Pass every image request on to the image tool as asked. The image model is NoobAI, an anime model
                trained on Danbooru: write its prompt as comma separated Danbooru tags, starting with
                "masterpiece, best quality, newest, absurdres, highres", then the rating ("explicit", "questionable"
                or "general"), then the subject, appearance, action, setting and style.
              '';
            };
          };
          imageModels = ["qwen-image" "chroma" "noobai"];
        };
        llama-swap = {
          enable = true;
          host = "manwe";
          macAddress = "9c:6b:00:9f:54:f2";
          broadcastAddress = "192.168.1.255";
          upstreamPort = inference.port;
          models = inference.servedModels;
          variants = lib.attrNames inference.thinkingBudgets;
          imageModels = lib.attrNames images.models;
          openFirewall = true;
        };
        ci-deps = {
          enable = true;
          repositories."chris/brickforge" = {};
          # Manwe has 16 cores to ulmo's 4
          builder = {
            enable = true;
            host = "manwe";
            macAddress = "9c:6b:00:9f:54:f2";
            broadcastAddress = "192.168.1.255";
          };
        };
        penpot = {
          enable = true;
          mcpTokens."chris@kruining.eu" = "penpot/mcp_token";
        };
      };

      home-automation = {
        home-assistant.enable = true;
        matter = {
          enable = true;
          interface = "enp2s0";
          thread.radio = "/dev/serial/by-id/usb-Itead_Sonoff_Zigbee_3.0_USB_Dongle_Plus_V2_207c207c66d7f011bb76ffe6daa565c4-if00-port0";
        };
      };

      networking = {
        ssh.enable = true;
        caddy = {
          waf = {
            enable = true;
            exclude = ["amarth.cloud" "auth.amarth.cloud"];
            # The runners push images into the registry from their podman networks, big binary bodies
            excludeClients = ["private_ranges"];
            # Matrix media is encrypted or opaque binary, inspecting the uploads makes them time out
            excludePaths = ["/_matrix/media/*" "/_matrix/client/v1/media/*"];
          };

          hosts = {
            # Expose amarht cloud stuff like this until I have a proper solution
            "auth.amarth.cloud" = ''
              reverse_proxy http://192.168.1.223:9092
            '';

            "amarth.cloud" = ''
              reverse_proxy http://192.168.1.223:8080
            '';

            # The udm's web portal with a certificate browsers trust, for the home network and the vpn only. Everyone else
            # has the connection dropped before anything is proxied. Over ipv6 home clients come from the home prefix, not a
            # private range. The udm's own certificate is self signed, caddy trusts exactly that one: after the udm gets a
            # new certificate, replace udm.pem with `echo | openssl s_client -connect 192.168.1.1:443 2>/dev/null | openssl x509`
            "udm.kruining.eu" = ''
              @outside not remote_ip private_ranges 2a0d:6e00:1dc9::/48
              abort @outside

              reverse_proxy https://192.168.1.1 {
                transport http {
                  tls_trust_pool file ${./udm.pem}
                  tls_server_name unifi.local
                }
              }
            '';
          };
        };
      };

      media.enable = true;
      media.glance.enable = true;
      media.nfs.enable = true;
      media.jellyfin.enable = true;
      media.servarr = {
        radarr = {
          enable = true;
          port = 2010;
          rootFolders = [
            "/var/media/movies"
          ];
        };

        sonarr = {
          enable = true;
          # debug = true;
          port = 2020;
          rootFolders = [
            "/var/media/series"
          ];
        };

        lidarr = {
          enable = true;
          # debug = true;
          port = 2030;
          rootFolders = [
            "/var/media/music"
          ];
        };

        prowlarr = {
          enable = true;
          # debug = true;
          port = 2040;
        };
      };

      observability = {
        alertmanager = {
          enable = true;
          matrix.enable = true;
        };
        alloy.enable = true;
        grafana.enable = true;
        loki.enable = true;
        security = {
          enable = true;
          # Over ipv6 home clients (git pushes too) come from the home prefix, not a private range
          internalNetworks = ["192.168.0.0/16" "2a0d:6e00:1dc9::/48"];
        };
        prometheus = {
          enable = true;
          ignoredSites = ["amarth.cloud" "auth.amarth.cloud" "darkch.at"];
        };
        tempo.enable = true;
        # uptime-kuma.enable = true;
      };

      # Alert only for now, the ssh and caddy logs it reads are watched by loki as well
      security = {
        crowdsec = {
          enable = true;
          trustedNetworks = ["2a0d:6e00:1dc9::/48"];
        };

        vaultwarden = {
          enable = true;
          database = {
            # type = "sqlite";
            # file = "/var/lib/vaultwarden/state.db";

            type = "postgresql";
            host = "localhost";
            port = 5432;
            sslMode = "disabled";
          };
        };
      };

      web = {
        brickforge.enable = true;
        searxng = {
          enable = true;
          openFirewall = true;
        };
      };
    };

    editor = {
      nano.enable = true;
    };
  };

  system.stateVersion = "23.11";
}
