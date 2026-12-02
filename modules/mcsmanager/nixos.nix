{
  config,
  lib,
  pkgs,
  attopkgs,
  ps,
  ...
}:
let
  s = ps.select config "mcsmanager";
  cfg = s.cfg;
  required = field: ps.require "mcsmanager" field cfg.${field};
  root = required "dataDir";
  keyFile = if cfg.generateDaemonKey then "${root}/daemon-key" else required "daemonKeyFile";
  webUser = required "webUser";
  daemonUser = required "daemonUser";
  group = required "group";
  listenAddress = if s.standalone then "127.0.0.1" else cfg.listenAddress;
  packageDir = "${attopkgs.mcsmanager}/share/mcsmanager";
  arch = if pkgs.stdenv.hostPlatform.isAarch64 then "arm64" else "x64";
  settings = pkgs.writeText "mcsmanager-runtime-settings.json" (
    builtins.toJSON {
      dataDir = root;
      inherit listenAddress;
      inherit (s) hostname standalone;
      inherit (cfg) webPort daemonPort;
      initialAdmin = cfg.initialAdminFile != null;
    }
  );
  # java<name> → <package>/bin/java; the JVM resolves its home through the symlink.
  javaCommands = pkgs.runCommand "mcsmanager-java-commands" { } (
    ''
      mkdir -p $out/bin
    ''
    + lib.concatStrings (
      lib.mapAttrsToList (name: package: ''
        ln -s ${lib.getBin package}/bin/java $out/bin/${lib.escapeShellArg "java${name}"}
      '') cfg.javaPackages
    )
  );
  nonRoot =
    user:
    user != "root"
    && builtins.hasAttr user config.users.users
    && config.users.users.${user}.uid != 0
    && config.users.users.${user}.group != "docker"
    && !lib.elem "docker" config.users.users.${user}.extraGroups;
  # ponytail: native games share the daemon UID; use per-game VMs for mutually untrusted tenants.
  service = kind: user: {
    description = "MCSManager native ${kind}";
    wantedBy = [ "multi-user.target" ];
    after = [
      "network.target"
    ]
    ++ lib.optional cfg.generateDaemonKey "mcsmanager-key.service"
    ++ lib.optional (kind == "web") "mcsmanager-daemon.service";
    requires = lib.optional cfg.generateDaemonKey "mcsmanager-key.service";
    wants = lib.optional (kind == "web") "mcsmanager-daemon.service";
    unitConfig.RequiresMountsFor = [
      root
      keyFile
    ]
    ++ lib.optional (kind == "web" && cfg.initialAdminFile != null) cfg.initialAdminFile;
    # Not mkDefault: NixOS always defines a default path, which would replace the whole list.
    path = [
      pkgs.bash
      pkgs.coreutils
      pkgs.procps
      pkgs.gnutar
      pkgs.unzip
    ]
    ++ lib.optionals (kind == "daemon") (
      [ pkgs.jre_headless ] ++ lib.optional (cfg.javaPackages != { }) javaCommands
    );
    serviceConfig = {
      Type = lib.mkDefault "simple";
      User = lib.mkDefault user;
      Group = lib.mkDefault group;
      WorkingDirectory = lib.mkDefault "${root}/${kind}";
      ExecStartPre = lib.mkDefault [
        # Recreate the tmpfiles layout (asset links) for late mounts and package updates, as root.
        "+${config.systemd.package}/bin/systemd-tmpfiles --create ${lib.escapeShellArg "--prefix=${root}/${kind}"}"
        "${lib.getExe attopkgs.mcsmanager-init} ${kind} ${settings}"
      ];
      ExecStart = lib.mkDefault "${pkgs.nodejs}/bin/node ${packageDir}/${kind}/app.js";
      LoadCredential = lib.mkDefault (
        [ "daemon-key:${keyFile}" ]
        ++ lib.optional (
          kind == "web" && cfg.initialAdminFile != null
        ) "initial-admin:${cfg.initialAdminFile}"
      );
      Restart = lib.mkDefault "on-failure";
      RestartSec = lib.mkDefault 5;
      TimeoutStopSec = lib.mkDefault "90s";
      UMask = lib.mkDefault "0077";
      NoNewPrivileges = lib.mkDefault true;
      ProtectSystem = lib.mkDefault "strict";
      ProtectHome = lib.mkDefault true;
      PrivateTmp = lib.mkDefault true;
      PrivateDevices = lib.mkDefault true;
      ProtectKernelTunables = lib.mkDefault true;
      ProtectKernelModules = lib.mkDefault true;
      ProtectKernelLogs = lib.mkDefault true;
      ProtectControlGroups = lib.mkDefault true;
      RestrictSUIDSGID = lib.mkDefault true;
      LockPersonality = lib.mkDefault true;
      CapabilityBoundingSet = lib.mkDefault [ ];
      RestrictAddressFamilies = lib.mkDefault [
        "AF_UNIX"
        "AF_INET"
        "AF_INET6"
      ];
      ReadWritePaths = lib.mkDefault [ "${root}/${kind}" ];
      InaccessiblePaths = [
        "-/run/docker.sock"
        "-/var/run/docker.sock"
      ];
    };
  };
in
{
  config = lib.mkMerge [
    { assertions = s.assertions; }
    (lib.mkIf s.enabled {
      assertions = [
        {
          assertion = !cfg.generateDaemonKey || cfg.daemonKeyFile == null || cfg.daemonKeyFile == keyFile;
          message = "mcsmanager: generated daemon keys live at dataDir/daemon-key; daemonKeyFile must be null or match that path.";
        }
        {
          assertion = nonRoot webUser && nonRoot daemonUser && webUser != daemonUser;
          message = "mcsmanager: declare separate existing non-root webUser and daemonUser accounts without Docker group membership.";
        }
        {
          assertion =
            group != "root"
            && group != "docker"
            && builtins.hasAttr group config.users.groups
            && config.users.groups.${group}.gid != 0;
          message = "mcsmanager: declare an existing non-root, non-Docker group.";
        }
        {
          assertion = cfg.webPort != cfg.daemonPort;
          message = "mcsmanager: webPort and daemonPort must differ.";
        }
        {
          assertion =
            !lib.elem cfg.webPort (cfg.tcpPorts ++ cfg.udpPorts)
            && !lib.elem cfg.daemonPort (cfg.tcpPorts ++ cfg.udpPorts);
          message = "mcsmanager: management listener ports cannot be published as game ports.";
        }
        {
          assertion =
            nonRoot config.systemd.services.mcsmanager-web.serviceConfig.User
            && nonRoot config.systemd.services.mcsmanager-daemon.serviceConfig.User
            &&
              config.systemd.services.mcsmanager-web.serviceConfig.User
              != config.systemd.services.mcsmanager-daemon.serviceConfig.User;
          message = "mcsmanager: systemd service users must remain separate non-root accounts without Docker access.";
        }
        {
          assertion =
            lib.all
              (
                actualGroup:
                actualGroup != "root"
                && actualGroup != "docker"
                && builtins.hasAttr actualGroup config.users.groups
                && config.users.groups.${actualGroup}.gid != 0
              )
              [
                config.systemd.services.mcsmanager-web.serviceConfig.Group
                config.systemd.services.mcsmanager-daemon.serviceConfig.Group
              ];
          message = "mcsmanager: effective systemd groups must remain non-root and non-Docker.";
        }
        {
          assertion = root != "/";
          message = "mcsmanager: dataDir must be a dedicated service directory, not the filesystem root.";
        }
        {
          assertion = lib.all (name: builtins.match "[A-Za-z0-9._+-]+" name != null) (
            lib.attrNames cfg.javaPackages
          );
          message = "mcsmanager: javaPackages names become java<name> commands; use only letters, digits and ._+-.";
        }
      ];
      systemd.tmpfiles.rules =
        let
          dir = path: user: "d ${builtins.toJSON "${root}/${path}"} 0700 ${user} ${group} -";
          link = path: target: "L+ ${builtins.toJSON "${root}/${path}"} - - - - ${packageDir}/${target}";
          tool = name: link "daemon/lib/${name}_linux_${arch}" "daemon/lib/${name}_linux_${arch}";
        in
        [
          "d ${builtins.toJSON root} 0711 root root -"
          (dir "web" webUser)
          (dir "web/data" webUser)
          (dir "web/data/User" webUser)
          (dir "web/logs" webUser)
          (link "web/public" "web/public")
          (dir "daemon" daemonUser)
          (dir "daemon/data" daemonUser)
          (dir "daemon/logs" daemonUser)
          (dir "daemon/lib" daemonUser)
          (tool "pty")
          (tool "file_zip")
          (tool "7z")
        ];
      systemd.services.mcsmanager-key = lib.mkIf cfg.generateDaemonKey {
        description = "Create the native MCSManager daemon credential once";
        after = [ "systemd-tmpfiles-setup.service" ];
        requires = [ "systemd-tmpfiles-setup.service" ];
        unitConfig = {
          ConditionPathExists = "!${keyFile}";
          RequiresMountsFor = [ root ];
        };
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          UMask = "0077";
        };
        script = ''
          keyTmp=$(${pkgs.coreutils}/bin/mktemp ${lib.escapeShellArg "${root}/.daemon-key.XXXXXX"})
          trap '${pkgs.coreutils}/bin/rm -f "$keyTmp"' EXIT
          ${pkgs.openssl}/bin/openssl rand -hex 32 > "$keyTmp"
          ${pkgs.coreutils}/bin/mv -T "$keyTmp" ${lib.escapeShellArg keyFile}
        '';
      };
      systemd.services.mcsmanager-web = service "web" webUser;
      systemd.services.mcsmanager-daemon = service "daemon" daemonUser;
    })
  ];
}
