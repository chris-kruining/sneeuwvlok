{
  config,
  lib,
  namespace,
  pkgs,
  ...
}: let
  inherit (lib) mkIf mkEnableOption mkOption types attrValues attrNames genAttrs concatStringsSep concatMap optionalString replaceStrings getExe;

  cfg = config.${namespace}.services.development.open-webui;
  zitadel = config.${namespace}.services.authentication.zitadel;
  oidc = zitadel.organization.nix.project.ulmo.application.open_webui;
  llama-swap = config.${namespace}.services.development.llama-swap;
  searxng = config.${namespace}.services.web.searxng;

  rootUrl = "https://${cfg.domain}";
  callback = "${rootUrl}/oauth/oidc/login/callback";
  api = "http://127.0.0.1:${toString llama-swap.port}/v1";

  roles = {
    user = "open_webui";
    admin = "open_webui_admin";
  };

  # Zitadel hands the project roles over as an object keyed by role name, open webui only reads a list or a string
  rolesClaim = "nix:open_webui:roles";

  db = "open-webui";

  # Every id llama-swap lists, the thinking variants included
  served = concatMap (model: [model] ++ map (variant: "${model}:${variant}") llama-swap.variants) (attrNames llama-swap.models);
  shown = id: cfg.models ? ${id};

  model = types.submodule {
    options = {
      name = mkOption {
        type = types.str;
        description = "The name it is shown under";
      };

      system = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Its system prompt, before the one of a chat";
      };

      imageModel = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "The image model a chat with it starts with, one of imageModels";
      };
    };
  };

  params = m: lib.optionalAttrs (m.system or null != null) {inherit (m) system;};
  meta = m: lib.optionalAttrs (m.imageModel or null != null) {imageModelId = "${imageConnection}:${m.imageModel}";};
  merge = column: "(coalesce(nullif(model.${column}, 'null'), '{}')::jsonb || excluded.${column}::jsonb)::text";

  quote = value: "'${replaceStrings ["'"] ["''"] value}'";

  imageConnection = "llama-swap";
  imageConnections = [
    {
      id = imageConnection;
      name = "llama-swap";
      type = "openai";
      url = api;
      key = "";
      config = {
        enable = true;
        capabilities = {
          image_generation = true;
          image_edit = false;
        };
        model_ids = cfg.imageModels;
        access_grants = [
          {
            principal_type = "user";
            principal_id = "*";
            permission = "read";
          }
        ];
        auth_type = "none";
        headers = {};
        # stable-diffusion.cpp wants sides divisible by 32
        size = "1024x1024";
        edit_size = "";
        steps = null;
        api_version = "";
        params = {};
        endpoint_method = "";
        workflow = "";
        nodes = [];
        edit_workflow = "";
        edit_nodes = [];
      };
    }
  ];

  package = pkgs.open-webui.overrideAttrs (old: {
    postPatch =
      (old.postPatch or "")
      + ''
        substituteInPlace backend/open_webui/config.py \
          --replace-fail "'image_generation.default_model': '''," \
            "'image_generation.default_model': os.getenv('IMAGE_GENERATION_DEFAULT_MODEL', '''), 'images.connections': JSONCodec.loads(os.getenv('IMAGE_CONNECTIONS', 'null')),"
      '';
  });

  values = f: ids: concatStringsSep ",\n  " (map f ids);

  # A row with the id of an upstream model overrides it, with its name, or with is_active false it is gone for everyone.
  # A shown row needs a read grant for every signed in user, or only admins see it
  modelsSql = pkgs.writeText "open-webui-models.sql" ''
    \set ON_ERROR_STOP on
    begin;

    insert into model (id, user_id, name, params, meta, is_active, created_at, updated_at)
    select id, ''', name, params, meta, active, now, now
    from (values
      ${values (id: let
        m = cfg.models.${id} or {name = id;};
      in "(${quote id}, ${quote m.name}, ${quote (builtins.toJSON (params m))}, ${quote (builtins.toJSON (meta m))}, ${lib.boolToString (shown id)})")
      served}
    ) as m(id, name, params, meta, active), (select extract(epoch from now())::bigint as now) as t
    on conflict (id) do update set
      name = excluded.name,
      params = ${merge "params"},
      meta = ${merge "meta"},
      is_active = excluded.is_active,
      updated_at = excluded.updated_at;
    ${optionalString (cfg.models != {}) ''

      insert into access_grant (id, resource_type, resource_id, principal_type, principal_id, permission, created_at)
      select md5('model:' || id), 'model', id, 'user', '*', 'read', extract(epoch from now())::bigint
      from (values
        ${values (id: "(${quote id})") (attrNames cfg.models)}
      ) as m(id)
      on conflict on constraint uq_access_grant_grant do nothing;
    ''}
    commit;
  '';
in {
  options.${namespace}.services.development.open-webui = {
    enable = mkEnableOption "Open WebUI, a chat ui for the local models behind llama-swap";

    domain = mkOption {
      type = types.str;
      default = "ai.kruining.eu";
      description = "The domain caddy serves Open WebUI at";
    };

    models = mkOption {
      type = types.attrsOf (types.coercedTo types.str (name: {inherit name;}) model);
      default = {};
      example = {"unsloth/Qwen4-35B-A3B-GGUF:IQ4_XS" = "Qwen";};
      description = "The models of llama-swap to offer, with the name they are shown under or their settings. Every other one is hidden";
    };

    imageModels = mkOption {
      type = types.listOf types.str;
      default = [];
      description = "The image models of llama-swap users pick from to generate images in chats, the first is the default";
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
      {
        assertion = lib.all (id: lib.elem id served) (attrNames cfg.models);
        message = "${namespace}.services.development.open-webui.models has a model llama-swap doesn't list";
      }
      {
        assertion = lib.all (id: lib.elem id llama-swap.imageModels) cfg.imageModels;
        message = "${namespace}.services.development.open-webui.imageModels has a model that isn't one of llama-swap's image models";
      }
      {
        assertion = lib.all (m: m.imageModel == null || lib.elem m.imageModel cfg.imageModels) (attrValues cfg.models);
        message = "${namespace}.services.development.open-webui.models has an imageModel that isn't one of its imageModels";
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
        inherit package;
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
          OPENAI_API_BASE_URL = api;

          # Each of these is a request to the model, and every request can wake manwe
          ENABLE_TITLE_GENERATION = "False";
          ENABLE_TAGS_GENERATION = "False";
          ENABLE_FOLLOW_UP_GENERATION = "False";
          ENABLE_AUTOCOMPLETE_GENERATION = "False";
          ENABLE_SEARCH_QUERY_GENERATION = "False";
          ENABLE_RETRIEVAL_QUERY_GENERATION = "False";
          ENABLE_IMAGE_PROMPT_GENERATION = "False";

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

          # A web_search tool the model calls itself, with its own query, so query generation can stay off. SearXNG
          # when this machine runs it, duckduckgo rate limits as soon as the model searches a bit
          ENABLE_WEB_SEARCH = "True";
        }
        // (
          if searxng.enable
          then {
            WEB_SEARCH_ENGINE = "searxng";
            SEARXNG_QUERY_URL = "http://127.0.0.1:${toString searxng.port}/search?q=<query>";
          }
          else {WEB_SEARCH_ENGINE = "duckduckgo";}
        )
        // {
          # These tools are on in a new chat, a model's own defaultFeatureIds still win
          DEFAULT_MODEL_METADATA = builtins.toJSON {
            defaultFeatureIds = ["web_search"] ++ lib.optional (cfg.imageModels != []) "image_generation";
          };
        }
        // lib.optionalAttrs (cfg.imageModels != []) {
          ENABLE_IMAGE_GENERATION = "True";
          IMAGE_CONNECTIONS = builtins.toJSON imageConnections;
          IMAGE_GENERATION_DEFAULT_MODEL = "${imageConnection}:${builtins.head cfg.imageModels}";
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

      # Open WebUI creates and migrates its tables before it answers on /health
      postStart = ''
        until ${getExe pkgs.curl} --silent --fail --output /dev/null http://127.0.0.1:${toString cfg.port}/health; do
          sleep 1
        done
        ${config.services.postgresql.package}/bin/psql --quiet "dbname=${db} host=/run/postgresql" --file ${modelsSql}
      '';

      # The wait above counts towards it. Starting alongside every other service, at boot or after a switch, took
      # open-webui over the default 90 seconds
      serviceConfig.TimeoutStartSec = "10min";
    };
  };
}
