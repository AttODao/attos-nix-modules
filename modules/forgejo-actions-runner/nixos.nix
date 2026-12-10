{
  config,
  lib,
  ps,
  ...
}:
let
  cfg = config.modules.forgejo-actions-runner;
  forgejo = ps.entries config "forgejo";
  localForgejo = ps.select config "forgejo";
  local = localForgejo.standalone || lib.any (entry: ps.isLocal config entry.cfg) forgejo;
  dockerTarget = ":docker://node:26.15.0-bookworm@sha256:b355f0cc26c413eda7a4e04be3d14a992b5aa37ee2a5d772f626f01f77c47255";
in
{
  # jobはこのhostで動く。このhostを信頼して任せられるworkflowのownerだけにForgejoでrunnerを登録する。
  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        assertions = [
          {
            assertion = cfg.uuid != null && cfg.tokenFile != null;
            message = "modules.forgejo-actions-runner.uuid and tokenFile must be supplied when enabled.";
          }
        ];
      }
      {
        services.forgejo-runner.instances.default = {
          enable = true;
          settings = {
            server.connections.default = {
              url = lib.mkDefault (
                if cfg.url != null then
                  cfg.url
                else if localForgejo.standalone then
                  ps.url localForgejo 3000
                else if builtins.length forgejo == 1 then
                  "https://${(builtins.head forgejo).hostname}"
                else
                  throw "Forgejo runner: register exactly one Forgejo hostname or set the native runner connection URL."
              );
              inherit (cfg) uuid;
            };
            runner = {
              fetch_interval = lib.mkIf (cfg.fetchInterval != null) cfg.fetchInterval;
              name = lib.mkDefault config.networking.hostName;
              labels = lib.mkIf cfg.docker (
                lib.mkDefault (
                  [
                    "ubuntu-latest:docker://ghcr.io/catthehacker/ubuntu:act-24.04@sha256:b61957198ea993423a935a2014dae245f26deaa90cc60834baab074910e8a006"
                    "docker${dockerTarget}"
                  ]
                  ++ map (label: "${label}${dockerTarget}") cfg.extraDockerLabels
                )
              );
            };
            # Jobs get the host Docker socket only when the consumer opts in via dockerHost.
            container = {
              docker_host = lib.mkIf cfg.docker (
                lib.mkDefault (if cfg.dockerHost == null then "-" else cfg.dockerHost)
              );
              options = lib.mkIf (cfg.docker && (cfg.jobLimits.cpus != null || cfg.jobLimits.memory != null)) (
                lib.mkDefault (
                  lib.concatStringsSep " " (
                    lib.optional (cfg.jobLimits.cpus != null) "--cpus=${toString cfg.jobLimits.cpus}"
                    ++ lib.optionals (cfg.jobLimits.memory != null) [
                      "--memory=${cfg.jobLimits.memory}"
                      "--memory-swap=${cfg.jobLimits.memory}"
                    ]
                  )
                )
              );
            };
          };
          secrets.server.connections.default.token_url = cfg.tokenFile;
        };

        systemd.services.forgejo-runner-default = {
          unitConfig.ConditionPathExists = lib.mkDefault [ cfg.tokenFile ];
          wants = lib.optional local "forgejo.service";
          after = lib.optional local "forgejo.service";
        };
      }
    ]
  );
}
