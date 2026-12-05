{
  config,
  lib,
  pkgs,
  ps,
  attopkgs,
  utils,
  ...
}:
let
  s = ps.select config "attotube";
  cfg = s.cfg;
  pkg = if cfg.package != null then cfg.package else attopkgs.attotube;
  ytdlp = if cfg.ytdlpPackage != null then cfg.ytdlpPackage else pkgs.yt-dlp;
  # Runs the self-updated zipapps; yt-dlp-ejs (optional-dependencies.default) solves YouTube's
  # JS challenges together with deno.
  python = pkgs.python3.withPackages (
    _: (ytdlp.dependencies or [ ]) ++ (ytdlp.optional-dependencies.default or [ ])
  );
  toml = pkgs.formats.toml { };
  saveRoot = ps.require "attotube" "saveRoot" cfg.saveRoot;
  stateDir = "/var/lib/${cfg.stateDirectory}";
  credentialDir = "/run/credentials/attotube.service";
  socketDir = "/run/attotube";
  nonNull = lib.filterAttrs (_: value: value != null);

  listen =
    let
      endpoint = ps.listen s 8660;
      address = if lib.hasInfix ":" endpoint.address then "[${endpoint.address}]" else endpoint.address;
    in
    "${address}:${toString endpoint.port}";

  settings = {
    inherit listen;
    public_origin = ps.url s 8660;
    state_dir = stateDir;
    ui_dir = "${pkg}/share/attotube/ui";
    timezone = if config.time.timeZone != null then config.time.timeZone else "UTC";
    save_root = saveRoot;
    library_folders = cfg.libraryFolders;
    auth = nonNull {
      trusted_proxies = cfg.trustedProxies;
      session_idle_hours = cfg.sessionIdleHours;
      session_max_days = cfg.sessionMaxDays;
    };
    tools = {
      ytdlp = "${ytdlp}/bin/yt-dlp";
      python = "${python}/bin/python3";
      ffmpeg_dir = "${pkgs.ffmpeg-headless.bin}/bin";
      path = [ "${pkgs.deno}/bin" ];
    };
    ytdlp = {
      self_update = cfg.selfUpdate;
      extra_args = cfg.ytdlpExtraArgs;
    };
    jellyfin = {
      url = cfg.jellyfinUrl;
      web_url = if cfg.jellyfinWebUrl != null then cfg.jellyfinWebUrl else "";
      path_map = map (m: { inherit (m) jellyfin host; }) cfg.jellyfinPathMap;
    }
    // lib.optionalAttrs (cfg.jellyfinApiKeyFile != null) {
      api_key_file = "${credentialDir}/jellyfin-api-key";
    };
  }
  // lib.optionalAttrs (cfg.controlSocketGroup != null) {
    control_socket = "${socketDir}/control.sock";
  };

  configToml = toml.generate "attotube.toml" settings;
  configFile = pkgs.runCommand "attotube-config-checked.toml" { } ''
    ${pkg}/bin/attotube check-config ${configToml}
    cp ${configToml} "$out"
  '';

  # The socket inherits the directory's group (setgid), so members of controlSocketGroup can
  # connect to it (0660) while the service keeps its own primary group.
  socketDirSetup = pkgs.writeShellScript "attotube-control-dir" ''
    set -eu
    ${pkgs.coreutils}/bin/chgrp ${lib.escapeShellArg cfg.controlSocketGroup} ${socketDir}
    ${pkgs.coreutils}/bin/chmod 2750 ${socketDir}
  '';

  # The same sandbox as the ytdl-sub units. No MemoryDenyWriteExecute: deno's JIT.
  hardening = {
    User = cfg.user;
    Group = cfg.group;
    StateDirectory = cfg.stateDirectory;
    StateDirectoryMode = "0700";
    # Downloads stay readable for Jellyfin; secrets are created 0600 by the server.
    UMask = "0022";
    NoNewPrivileges = true;
    PrivateTmp = true;
    PrivateDevices = true;
    PrivateUsers = true;
    ProtectSystem = "strict";
    ProtectHome = true;
    ProtectKernelTunables = true;
    ProtectKernelModules = true;
    ProtectKernelLogs = true;
    ProtectControlGroups = true;
    ProtectClock = true;
    ProtectHostname = true;
    ProtectProc = "invisible";
    ProcSubset = "pid";
    RestrictNamespaces = true;
    RestrictRealtime = true;
    RestrictSUIDSGID = true;
    LockPersonality = true;
    SystemCallArchitectures = "native";
    CapabilityBoundingSet = "";
    RestrictAddressFamilies = [
      "AF_UNIX"
      "AF_INET"
      "AF_INET6"
    ];
  };

  # --- migration from ytdl-sub (started by hand) ---------------------------------------------
  migrateFrom = cfg.migrateFrom;
  # rename(2) fails with EXDEV between two mount points even on one file system, and every
  # ReadWritePaths entry is its own bind mount: the units get the common parent instead.
  commonParent =
    a: b:
    let
      split = p: lib.filter (c: c != "") (lib.splitString "/" p);
      go =
        xs: ys:
        if xs != [ ] && ys != [ ] && builtins.head xs == builtins.head ys then
          [ (builtins.head xs) ] ++ go (builtins.tail xs) (builtins.tail ys)
        else
          [ ];
    in
    "/" + lib.concatStringsSep "/" (go (split a) (split b));
  migrateRoot = commonParent saveRoot migrateFrom;
  migrateArgs =
    apply:
    utils.escapeSystemdExecArgs (
      [
        "${pkg}/bin/attotube"
        "migrate-ytdl-sub"
        "--config"
        "${configFile}"
        "--source"
        migrateFrom
      ]
      ++ lib.concatLists (
        lib.mapAttrsToList (name: target: [
          "--subscription"
          "${name}=${target}"
        ]) cfg.migrateSubscriptions
      )
      ++ lib.optional apply "--apply"
    )
    # %d is the unit's credentials directory.
    + lib.optionalString (cfg.migrateCookieFile != null) " --cookie-file %d/migrate-cookie";
  migrateUnit = apply: {
    description =
      if apply then
        "AttOTube: move the ytdl-sub downloads (started by hand)"
      else
        "AttOTube: plan the move of the ytdl-sub downloads (dry run, started by hand)";
    environment.RUST_LOG = lib.mkDefault "info";
    unitConfig.RequiresMountsFor = [
      saveRoot
      migrateFrom
    ];
    serviceConfig = hardening // {
      Type = "oneshot";
      ExecStart = migrateArgs apply;
      ReadWritePaths = [ migrateRoot ];
      LoadCredential = lib.optional (
        cfg.migrateCookieFile != null
      ) "migrate-cookie:${cfg.migrateCookieFile}";
    };
  };
in
{
  config = lib.mkIf s.enabled (
    lib.mkMerge [
      {
        assertions = lib.optional (migrateFrom != null) {
          assertion = migrateRoot != "/" && migrateFrom != saveRoot;
          message = "attotube.migrateFrom and saveRoot must be different directories with a common parent other than /.";
        };

        modules.attotube-settings = settings;

        users.users = lib.mkIf (cfg.user == "attotube") {
          attotube = {
            isSystemUser = true;
            inherit (cfg) group;
            description = "AttOTube video downloader";
          };
        };
        users.groups = lib.mkIf (cfg.group == "attotube") { attotube = { }; };

        # `sudo attotube passwd --config /etc/attotube/config.toml` sets the login password.
        environment.systemPackages = [ pkg ];
        environment.etc."attotube/config.toml".source = configFile;

        systemd.tmpfiles.settings."10-attotube" =
          lib.genAttrs ([ saveRoot ] ++ map (name: "${saveRoot}/${name}") cfg.libraryFolders)
            (_: {
              d = {
                mode = "0755";
                inherit (cfg) user group;
              };
            });

        systemd.services.attotube = ps.afterNetworkOnline // {
          description = "AttOTube video downloader";
          wantedBy = [ "multi-user.target" ];
          environment.RUST_LOG = lib.mkDefault "info";
          unitConfig.RequiresMountsFor = [ saveRoot ];
          serviceConfig =
            hardening
            // {
              ExecStart = "${pkg}/bin/attotube serve --config ${configFile}";
              ReadWritePaths = [ saveRoot ];
              LoadCredential = lib.optional (
                cfg.jellyfinApiKeyFile != null
              ) "jellyfin-api-key:${cfg.jellyfinApiKeyFile}";
              Restart = "always";
              RestartSec = 5;
            }
            // lib.optionalAttrs (cfg.controlSocketGroup != null) {
              RuntimeDirectory = "attotube";
              RuntimeDirectoryMode = "0750";
              ExecStartPre = "+${socketDirSetup}";
            };
        };

        networking.firewall = ps.backendFirewall config s [ ];
      }
      (lib.mkIf (migrateFrom != null) {
        systemd.services.attotube-migrate-dry-run = migrateUnit false;
        systemd.services.attotube-migrate = migrateUnit true;
      })
    ]
  );
}
