{
  config,
  lib,
  namespace,
  ...
}: let
  inherit (lib) mkIf mkEnableOption mkOption types attrValues genAttrs concatStringsSep;

  cfg = config.${namespace}.services.development.open-webui;
  zitadel = config.${namespace}.services.authentication.zitadel;
  oidc = zitadel.organization.nix.project.ulmo.application.open_webui;
  llama-swap = config.${namespace}.services.development.llama-swap;

  rootUrl = "https://${cfg.domain}";
  callback = "${rootUrl}/oauth/oidc/login/callback";

  roles = {
    user = "open_webui";
    admin = "open_webui_admin";
  };

  # Zitadel hands the project roles over as an object keyed by role name, open webui only reads a list or a string
  rolesClaim = "nix:open_webui:roles";

  db = "open-webui";
in {
  options.${namespace}.services.development.open-webui = {
    enable = mkEnableOption "Open WebUI, a chat ui for the local models behind llama-swap";

    domain = mkOption {
      type = types.str;
      default = "ai.kruining.eu";
      description = "The domain caddy serves Open WebUI at";
    };

    port = mkOption {
      type = types.port;
      default = 5030;
      description = "The loopback port of the web ui behind caddy";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = llama-swap.enable;
        message = "${namespace}.services.development.open-webui talks to the models through llama-swap on this machine";
      }
    ];

    ${namespace}.services = {
      authentication.zitadel.organization.nix = {
        project.ulmo = {
          role = genAttrs (attrValues roles) (_: {group = "open-webui";});

          application.open_webui = {
            redirectUris = [callback];
            grantTypes = ["authorizationCode"];
            responseTypes = ["code"];
            exportMap = {
              client_id = "OAUTH_CLIENT_ID";
              client_secret = "OAUTH_CLIENT_SECRET";
            };
            restartUnits = ["open-webui.service"];
          };
        };

        # Always sets the claim, also when empty: without it open webui lets a new user in as `pending` instead of refusing
        action.openWebuiRoles = {
          script = ''
            (ctx, api) => {
              const roles = (ctx.v1.user.grants ? ctx.v1.user.grants.grants : [])
                .filter(grant => grant.projectId === '${"$"}{zitadel_project.nix_ulmo.id}')
                .flatMap(grant => grant.roles)
                .filter(role => ${builtins.toJSON (attrValues roles)}.includes(role));

              api.v1.claims.setClaim('${rolesClaim}', roles.join(','));
            }
          '';
        };

        triggers = [
          {
            flowType = "customiseToken";
            triggerType = "preUserinfoCreation";
            actions = ["openWebuiRoles"];
          }
        ];
      };

      networking.caddy = {
        hosts.${cfg.domain} = ''
          reverse_proxy http://127.0.0.1:${toString cfg.port}
        '';
      };
    };

    services = {
      open-webui = {
        enable = true;
        host = "127.0.0.1";
        inherit (cfg) port;
        # The client id and secret, written by tofu-zitadel
        environmentFile = "${oidc.directory}/env";

        environment = {
          SCARF_NO_ANALYTICS = "True";
          DO_NOT_TRACK = "True";
          ANONYMIZED_TELEMETRY = "False";
          ENABLE_VERSION_UPDATE_CHECK = "False";

          WEBUI_URL = rootUrl;
          # Nix owns the settings, open webui would otherwise keep its own copy in the database and ignore these
          ENABLE_PERSISTENT_CONFIG = "False";
          DATABASE_URL = "postgresql+psycopg://${db}@/${db}?host=/run/postgresql";

          ENABLE_OLLAMA_API = "False";
          OPENAI_API_BASE_URL = "http://127.0.0.1:${toString llama-swap.port}/v1";

          # Each of these is a request to the model, and every request can wake manwe
          ENABLE_TITLE_GENERATION = "False";
          ENABLE_TAGS_GENERATION = "False";
          ENABLE_FOLLOW_UP_GENERATION = "False";
          ENABLE_AUTOCOMPLETE_GENERATION = "False";
          ENABLE_SEARCH_QUERY_GENERATION = "False";
          ENABLE_RETRIEVAL_QUERY_GENERATION = "False";

          # Zitadel is the only way in
          ENABLE_SIGNUP = "False";
          ENABLE_LOGIN_FORM = "False";
          ENABLE_OAUTH_SIGNUP = "True";
          OAUTH_PROVIDER_NAME = "Zitadel";
          OPENID_PROVIDER_URL = "${zitadel.issuer}/.well-known/openid-configuration";
          OPENID_REDIRECT_URI = callback;
          DEFAULT_USER_ROLE = "pending";
          ENABLE_OAUTH_ROLE_MANAGEMENT = "True";
          OAUTH_ROLES_CLAIM = rolesClaim;
          OAUTH_ALLOWED_ROLES = concatStringsSep "," (attrValues roles);
          OAUTH_ADMIN_ROLES = roles.admin;
        };
      };

      postgresql = {
        ensureDatabases = [db];
        ensureUsers = [
          {
            name = db;
            ensureDBOwnership = true;
          }
        ];
      };
    };

    systemd.services.open-webui = {
      after = ["postgresql.service"];
      requires = ["postgresql.service"];
    };
  };
}
