{
  config,
  lib,
  attopkgs,
  ...
}:
let
  inherit (lib) mkOption types;
  cfg = config.modules.heavy;
  size = types.strMatching "[0-9]+[KMGT]?|infinity";
in
{
  options.modules.heavy = {
    enable = lib.mkEnableOption "the heavy command: per-host serialization and memory limits for heavy jobs, with dispatch to a larger host";
    memoryHigh = mkOption {
      type = size;
      default = "4G";
      description = "MemoryHigh of the scope that runs a local heavy job.";
    };
    memoryMax = mkOption {
      type = size;
      default = "6G";
      description = "MemoryMax of the scope that runs a local heavy job.";
    };
    remotes = mkOption {
      type = types.listOf (
        types.submodule {
          options = {
            name = mkOption {
              type = types.strMatching "[a-z0-9][a-z0-9-]*";
              description = "Name used by --remote and HEAVY_HOST.";
            };
            ssh = mkOption {
              type = types.nonEmptyStr;
              description = "SSH destination; the calling user's SSH configuration and keys are used.";
            };
          };
        }
      );
      default = [ ];
      description = "Hosts tried in order by `heavy run --auto`; the first reachable one runs the job. Each remote needs modules.heavy enabled too.";
    };
    pruneAfterDays = mkOption {
      type = types.ints.unsigned;
      default = 14;
      description = ''
        Days after which a copy that clients unpacked into `~/.cache/heavy/<client host>/` on this host for a remote run is deleted, counted from the last run that used it (the copy directory's ctime; every remote run replaces the copy).
        A daily user timer (`heavy-prune.timer`, every user with a `~/.cache/heavy`) runs `heavy prune`, which keeps the copy of the job running at that moment; it is also the default of `heavy prune --days`.
        `0` disables the timer and the default.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ attopkgs.heavy ];
    environment.etc."heavy/config.json".text = builtins.toJSON {
      lockFile = "/run/heavy/lock";
      ownerFile = "/run/heavy/owner";
      # Written by attos-jobs pause; while it exists this host refuses heavy jobs.
      pauseFile = "/run/heavy/paused";
      inherit (cfg) memoryHigh memoryMax;
      remotes = map (r: { inherit (r) name ssh; }) cfg.remotes;
      oomScoreAdjust = 1000;
      remoteDir = ".cache/heavy";
      inherit (cfg) pruneAfterDays;
      excludes = [
        ".git"
        "target"
        "result"
        "node_modules"
        ".direnv"
        ".devenv"
      ];
    };
    # Remote copies are never removed by the run that made them; each user
    # prunes their own on the receiving host. The user manager of an SSH-only
    # user runs only while it is logged in; Persistent catches up then.
    systemd.user.services.heavy-prune = lib.mkIf (cfg.pruneAfterDays > 0) {
      description = "Delete heavy remote copies unused for ${toString cfg.pruneAfterDays} days";
      unitConfig.ConditionPathIsDirectory = "%h/.cache/heavy";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${lib.getExe attopkgs.heavy} prune";
        # 75: a job holds the lock without a recorded owner; try next time.
        SuccessExitStatus = 75;
        Nice = 19;
        IOSchedulingClass = "idle";
      };
    };
    systemd.user.timers.heavy-prune = lib.mkIf (cfg.pruneAfterDays > 0) {
      description = "Daily prune of heavy remote copies";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "daily";
        Persistent = true;
        RandomizedDelaySec = "1h";
      };
    };
    # Every local user shares one lock per host.
    systemd.tmpfiles.settings."10-heavy" = {
      "/run/heavy".d = {
        mode = "0755";
        user = "root";
        group = "root";
      };
      "/run/heavy/lock".f = {
        mode = "0666";
        user = "root";
        group = "root";
      };
      "/run/heavy/owner".f = {
        mode = "0666";
        user = "root";
        group = "root";
      };
    };
  };
}
