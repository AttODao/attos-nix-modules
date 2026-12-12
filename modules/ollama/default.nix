{
  config,
  lib,
  options,
  ps,
  ...
}:
let
  s = ps.select config "ollama";
  root = ps.require "ollama" "dataDir" s.cfg.dataDir;
  ollamaUrl =
    if s.standalone && s.cfg.ollamaUrl == null then
      "http://127.0.0.1:${toString config.services.ollama.port}"
    else
      ps.require "ollama" "ollamaUrl" s.cfg.ollamaUrl;
  searchRoutes = lib.filter (route: route.service == "searxng") (ps.routes config);
  localSearch = ps.select config "searxng";
  searchEnabled = !s.standalone || config.modules.searxng.enable;
  webuiDependencies =
    lib.optional (!s.standalone) (ps.networkUnit s)
    ++ [
      "ollama.service"
      "ollama-model-loader.service"
    ]
    ++ lib.optional localSearch.enabled "searx.service";
  searxngUrl =
    if s.standalone then
      "http://127.0.0.1:8081/search"
    else
      ps.require "ollama" "an enabled SearXNG registry entry" (
        if searchRoutes == [ ] then null else "${(builtins.head searchRoutes).cfg.backendUrl}/search"
      );
in
{
  imports = [
    ./catalog.nix
    ./nixos.nix
    ../docker
    ../searxng
  ];

  options.modules = ps.moduleOptions "ollama" (
    ps.common "Ollama with optional Open WebUI"
    //
      lib.mapAttrs
        (
          name: option:
          lib.mkOption (
            {
              inherit (option) type default description;
            }
            # The attribute set's shape must not force `option`: the standalone Home Manager export
            # evaluates these declarations without NixOS, where options.services does not exist.
            // lib.optionalAttrs (builtins.elem name [
              "package"
              "modelsDir"
            ]) { inherit (option) defaultText; }
          )
        )
        (
          lib.getAttrs [
            "package"
            "home"
            "modelsDir"
            "port"
            "loadModels"
            "environmentVariables"
          ] options.services.ollama
        )
    // {
      listenAddress = lib.mkOption {
        inherit (options.services.ollama.host) type default;
        description = "Address the native Ollama API listens on (services.ollama.host). The module never opens the firewall for it; admit clients with the consumer's source/interface rules.";
      };
      webui = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Also run the Open WebUI frontend in Docker. A public deployment then needs an enabled SearXNG registry entry. False runs only Ollama and creates no HTTP proxy route.";
      };
      customModels = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              from = lib.mkOption {
                type = lib.types.nonEmptyStr;
                description = "Base model of the Modelfile (FROM). List it in loadModels so it is pulled before the model is created.";
              };
              parameters = lib.mkOption {
                type = lib.types.attrsOf (
                  lib.types.oneOf [
                    lib.types.int
                    lib.types.float
                    lib.types.nonEmptyStr
                  ]
                );
                default = { };
                example = {
                  num_ctx = 65536;
                };
                description = "Modelfile PARAMETER lines (name = value).";
              };
            };
          }
        );
        default = { };
        example = {
          "gemma4-long" = {
            from = "gemma4:e2b";
            parameters.num_ctx = 65536;
          };
        };
        description = "Models created with `ollama create <name>` from a generated Modelfile by `ollama-custom-models.service` each time ollama.service starts. The base model's weights are reused, so a model that differs only in parameters adds no download. Models removed here are left installed.";
      };
      resources = lib.mkOption {
        type = lib.types.submodule {
          options = {
            nice = lib.mkOption {
              type = lib.types.nullOr (lib.types.ints.between (-20) 19);
              default = null;
              description = "Nice= of ollama.service; null keeps the systemd default.";
            };
            cpuWeight = lib.mkOption {
              type = lib.types.nullOr (lib.types.ints.between 1 10000);
              default = null;
              description = "CPUWeight= of ollama.service; null keeps the systemd default (100).";
            };
            memoryHigh = lib.mkOption {
              type = lib.types.nullOr (lib.types.strMatching "[0-9]+[KMGT]?|infinity");
              default = null;
              description = "MemoryHigh= of ollama.service (throttle and reclaim above it); null sets none.";
            };
            memoryMax = lib.mkOption {
              type = lib.types.nullOr (lib.types.strMatching "[0-9]+[KMGT]?|infinity");
              default = null;
              description = "MemoryMax= of ollama.service (OOM-kill inside the unit above it); null sets none. iGPU carve-out VRAM is not charged to the unit.";
            };
            oomScoreAdjust = lib.mkOption {
              type = lib.types.nullOr (lib.types.ints.between (-1000) 1000);
              default = null;
              description = "OOMScoreAdjust= of ollama.service, so the kernel OOM killer picks it before other work on a shared host; null keeps 0.";
            };
          };
        };
        default = { };
        description = "Resource limits of ollama.service for hosts where inference must not disturb other work.";
      };
      dataDir = ps.pathOption "Open WebUI root whose data/ directory holds its database and secret key; required when webui is enabled.";
      ollamaUrl = lib.mkOption {
        type = lib.types.nullOr lib.types.nonEmptyStr;
        default = null;
        description = "Ollama URL that Open WebUI calls. Standalone defaults to http://127.0.0.1:<services.ollama.port> (the container uses host networking); a public WebUI requires an address reachable from the container's Docker bridge. Routing and firewall stay with the consumer.";
      };
    }
  );

  config = lib.mkMerge [
    { assertions = s.assertions; }
    (lib.mkIf (s.enabled && s.cfg.webui) {
      modules.docker.enable = true;
      # Fixed interface so the consumer firewall can admit Open WebUI to a host Ollama listener.
      modules.docker.networks = lib.mkIf (!s.standalone) {
        ${ps.network s}.options."com.docker.network.bridge.name" = "br-open-webui";
      };

      systemd.tmpfiles.rules = [
        "d ${builtins.toJSON root} 0700 root root -"
        "d ${builtins.toJSON "${root}/data"} 0700 root root -"
      ];
      systemd.services.docker-open-webui = {
        unitConfig.RequiresMountsFor = [ root ];
        wants = webuiDependencies;
        after = webuiDependencies;
      };
      virtualisation.oci-containers.containers.open-webui = {
        image = lib.mkDefault "ghcr.io/open-webui/open-webui:v0.14.0@sha256:91698f9fdb11b70a07db780f95a1d4dd06ffdfa36a0830424bb0ff4312e12c10";
        environment = lib.mapAttrs (_: lib.mkDefault) (
          {
            WEBUI_URL = ps.url s 8080;
            OLLAMA_BASE_URL = ollamaUrl;
            WEBUI_SECRET_KEY_FILE = "/app/backend/data/.webui_secret_key";
            DEFAULT_MODEL_METADATA = builtins.toJSON {
              capabilities = {
                builtin_tools = true;
                code_interpreter = true;
                terminal = false;
                web_search = searchEnabled;
              };
              defaultFeatureIds = lib.optional searchEnabled "web_search" ++ [ "code_interpreter" ];
            };
            ENABLE_WEB_SEARCH = lib.boolToString searchEnabled;
            ENABLE_RAG_HYBRID_SEARCH = "true";
            ENABLE_CODE_EXECUTION = "true";
            ENABLE_CODE_INTERPRETER = "true";
            ENABLE_CONTEXT_COMPACTION = "true";
          }
          // lib.optionalAttrs searchEnabled {
            WEB_SEARCH_ENGINE = "searxng";
            SEARXNG_QUERY_URL = searxngUrl;
            SEARXNG_LANGUAGE = "all";
            WEB_SEARCH_RESULT_COUNT = "3";
            WEB_SEARCH_CONCURRENT_REQUESTS = "2";
            WEB_LOADER_CONCURRENT_REQUESTS = "3";
            WEB_FETCH_MAX_CONTENT_LENGTH = "20000";
          }
          // {
            DEFAULT_MODEL_PARAMS = builtins.toJSON { function_calling = "native"; };
            RAG_EMBEDDING_ENGINE = "ollama";
            RAG_EMBEDDING_MODEL = "embeddinggemma";
            RAG_OLLAMA_BASE_URL = ollamaUrl;
            CODE_EXECUTION_ENGINE = "pyodide";
            CODE_INTERPRETER_ENGINE = "pyodide";
            ENABLE_PYODIDE_FILE_PERSISTENCE = "false";
            CONTEXT_COMPACTION_MODEL = "lfm2.5:8b-a1b-q4_K_M";
            CONTEXT_COMPACTION_TOKEN_THRESHOLD = "24000";
            CONTEXT_COMPACTION_TOKEN_CAP = "32000";
            CONTEXT_COMPACTION_RETENTION_PERCENTAGE = "40";
          }
          // lib.optionalAttrs s.standalone {
            HOST = "127.0.0.1";
            PORT = "8080";
          }
        );
        autoRemoveOnStop = lib.mkDefault false;
        # Standalone: backend/start.sh passes HOST/PORT to uvicorn, and host networking
        # reaches loopback Ollama without widening either service's listener.
        extraOptions = lib.mkDefault [
          "--restart=unless-stopped"
          (if s.standalone then "--network=host" else "--network-alias=open-webui")
        ];
        volumes = lib.mkDefault [
          "${root}/data:/app/backend/data"
          "/etc/localtime:/etc/localtime:ro"
        ];
        ports = lib.mkIf (!s.standalone) (lib.mkDefault (ps.publish s 8080 8080));
        networks = lib.mkDefault (lib.optional (!s.standalone) (ps.network s));
      };
    })
  ];
}
