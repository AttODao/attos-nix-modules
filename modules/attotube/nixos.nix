{
  config,
  lib,
  pkgs,
  ps,
  attopkgs,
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

  # No MemoryDenyWriteExecute: deno's JIT.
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
in
{
  config = lib.mkIf s.enabled {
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
      lib.genAttrs ([ saveRoot ] ++ map (name: "${saveRoot}/${name}") cfg.libraryFolders) (_: {
        d = {
          mode = "0755";
          inherit (cfg) user group;
        };
      })
      # The socket inherits the directory's group (setgid), so members of controlSocketGroup
      # can connect to it (0660) while the service keeps its own primary group. Not a
      # RuntimeDirectory: systemd resets that directory's owner and mode before every Exec*
      # command, which undid an ExecStartPre chgrp/chmod.
      // lib.optionalAttrs (cfg.controlSocketGroup != null) {
        ${socketDir}.d = {
          mode = "2750";
          inherit (cfg) user;
          group = cfg.controlSocketGroup;
        };
      };

    systemd.services.attotube = ps.afterNetworkOnline // {
      description = "AttOTube video downloader";
      wantedBy = [ "multi-user.target" ];
      environment.RUST_LOG = lib.mkDefault "info";
      unitConfig.RequiresMountsFor = [ saveRoot ];
      serviceConfig = hardening // {
        ExecStart = "${pkg}/bin/attotube serve --config ${configFile}";
        ReadWritePaths = [ saveRoot ] ++ lib.optional (cfg.controlSocketGroup != null) socketDir;
        LoadCredential = lib.optional (
          cfg.jellyfinApiKeyFile != null
        ) "jellyfin-api-key:${cfg.jellyfinApiKeyFile}";
        Restart = "always";
        RestartSec = 5;
      };
    };

    networking.firewall = ps.backendFirewall config s [ ];
  };
}
