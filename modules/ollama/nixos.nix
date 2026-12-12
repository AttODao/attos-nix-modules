{
  config,
  lib,
  pkgs,
  ps,
  ...
}:
let
  s = ps.select config "ollama";
  cfg = s.cfg;
  resources = cfg.resources;
  modelfile =
    model:
    pkgs.writeText "ollama-modelfile" (
      lib.concatLines (
        [ "FROM ${model.from}" ]
        ++ lib.mapAttrsToList (name: value: "PARAMETER ${name} ${toString value}") model.parameters
      )
    );
in
{
  config = lib.mkIf s.enabled {
    services.ollama = {
      enable = true;
      package = lib.mkDefault cfg.package;
      home = lib.mkDefault cfg.home;
      modelsDir = lib.mkDefault cfg.modelsDir;
      host = lib.mkDefault cfg.listenAddress;
      port = lib.mkDefault cfg.port;
      loadModels = lib.mkDefault cfg.loadModels;
      environmentVariables = lib.mapAttrs (_: lib.mkDefault) (
        {
          OLLAMA_NO_CLOUD = "1";
          OLLAMA_CONTEXT_LENGTH = "32768";
          OLLAMA_NUM_PARALLEL = "1";
          OLLAMA_KEEP_ALIVE = "10m";
        }
        // cfg.environmentVariables
      );
    };

    systemd.services.ollama = {
      inherit (ps.afterNetworkOnline) wants after;
      unitConfig.RequiresMountsFor = [
        config.services.ollama.home
        config.services.ollama.modelsDir
      ];
      serviceConfig = {
        Restart = lib.mkDefault "on-failure";
        RestartSec = lib.mkDefault "5s";
      }
      // lib.filterAttrs (_: value: value != null) {
        Nice = resources.nice;
        CPUWeight = resources.cpuWeight;
        MemoryHigh = resources.memoryHigh;
        MemoryMax = resources.memoryMax;
        OOMScoreAdjust = resources.oomScoreAdjust;
      };
    };

    # `ollama create` with an unchanged Modelfile rewrites the same manifest, so every start of
    # ollama.service may run it. A missing base model is pulled by the server first.
    systemd.services.ollama-custom-models = lib.mkIf (cfg.customModels != { }) {
      description = "Create the declared Ollama models";
      wantedBy = [
        "multi-user.target"
        "ollama.service"
      ];
      after = [
        "ollama.service"
      ]
      ++ lib.optional (config.services.ollama.loadModels != [ ]) "ollama-model-loader.service";
      bindsTo = [ "ollama.service" ];
      environment = config.systemd.services.ollama.environment;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        DynamicUser = true;
        # ollama.service may not listen yet; retry with bounded backoff.
        Restart = "on-failure";
        RestartSec = "5s";
        RestartMaxDelaySec = "10min";
        RestartSteps = 10;
      };
      script = lib.concatLines (
        lib.mapAttrsToList (
          name: model:
          "${lib.getExe config.services.ollama.package} create ${lib.escapeShellArg name} -f ${modelfile model}"
        ) cfg.customModels
      );
    };
  };
}
