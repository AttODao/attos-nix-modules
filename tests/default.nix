# Evaluation-only tests of the shared modules (flake checks; `nix flake check --no-build`).
#
# - modules-disabled: a minimal NixOS system with nixosModules.default and nothing enabled must not
#   differ from the same system without the shared modules (packages, units, /etc, users, firewall,
#   enabled services/programs). Intentional differences go into `allowed` below.
# - module-<name>: the minimal system with only that feature enabled evaluates to a toplevel
#   drvPath. The list comes from the directories in modules/, so new modules are tested
#   automatically; required options get values from ./fixtures.nix.
# - home-manager-<name>: a standalone Home Manager configuration with homeManager.<name>
#   (flake.modules.homeManager), for every feature with a home.nix that works without NixOS.
# - home-manager-unknown-option: a misspelt modules.* setting fails the standalone evaluation.
# Skipped features are listed with the reason (`skip`, `hmSkip`).
{
  lib,
  nixpkgs,
  home-manager,
  system,
  nixosModule,
  homeModules,
}:
let
  fixtures = import ./fixtures.nix { inherit lib hostName; };
  hostName = "attos-test";
  pkgs = import nixpkgs {
    inherit system;
    config.allowUnfree = true;
  };

  base = {
    nixpkgs.hostPlatform = system;
    nixpkgs.config.allowUnfree = true;
    fileSystems."/" = {
      device = "/dev/disk/by-label/nixos";
      fsType = "ext4";
    };
    boot.loader.grub.enable = false;
    networking.hostName = hostName;
    system.stateVersion = "26.05";
    # The manuals evaluate every option's documentation; that only costs memory here.
    documentation.enable = false;
  };
  nixos = modules: nixpkgs.lib.nixosSystem { modules = [ base ] ++ modules; };

  dirs = map baseNameOf (import ../modules).imports;
  shared = nixos [ nixosModule ];

  # Public services: `modules.<name>` is the standalone submodule from ps.moduleOptions, and the
  # check enables the public registry record (modules.public-services.<FQDN>.<name>) instead.
  publicServices = lib.filter (
    name: shared.options.modules ? ${name} && lib.isOption shared.options.modules.${name}
  ) dirs;

  # Directories without a module-<name> check, with the reason.
  skip = {
    home-manager = "no enable option; every check with a Home Manager user uses it";
    public-services = "the registry itself; each service check fills it";
  };

  enable =
    name:
    if lib.elem name publicServices then
      {
        modules.public-services."${name}.${hostName}.example".${name} = {
          enable = true;
          host = hostName;
        }
        // fixtures.services.${name} or { };
      }
    else
      { modules.${name}.enable = true; };

  hmUser = {
    users.users.tester.isNormalUser = true;
    modules.home-manager.users = [ "tester" ];
    home-manager.sharedModules = [ { manual.manpages.enable = false; } ];
  };

  moduleChecks = lib.listToAttrs (
    map (name: {
      name = "module-${name}";
      value =
        (nixos [
          nixosModule
          hmUser
          (enable name)
          (fixtures.modules.${name} or { })
        ]).config.system.build.toplevel;
    }) (lib.filter (name: !skip ? ${name}) dirs)
  );

  # Features whose home.nix cannot run without NixOS, with the reason.
  hmSkip = {
    hyprland = "home.nix reads osConfig.programs.hyprland.{package,portalPackage} (NixOS programs.hyprland)";
    attos-mouse = "home.nix reads osConfig.programs.uwsm.package (NixOS programs.uwsm)";
  };

  # Same evaluation as home-manager.lib.homeManagerConfiguration.
  homeManager =
    modules:
    import "${home-manager}/lib/eval-config.nix" {
      inherit pkgs;
      modules = modules ++ [
        {
          home = {
            username = "tester";
            homeDirectory = "/home/tester";
            stateVersion = "26.05";
          };
          manual.manpages.enable = false;
        }
      ];
    };

  homeChecks = lib.mapAttrs' (name: module: {
    name = "home-manager-${name}";
    value =
      (homeManager [
        module
        (fixtures.home.${name} or { })
      ]).activationPackage;
  }) (lib.filterAttrs (name: _: name != "default" && !hmSkip ? ${name}) homeModules);

  # A misspelt setting must fail instead of disappearing into the standalone NixOS-side evaluation
  # (home-manager-foot is the same configuration without the typo).
  homeUnknownOption =
    let
      result =
        builtins.tryEval
          (homeManager [
            homeModules.foot
            { modules.foot.enabel = true; }
          ]).activationPackage.drvPath;
    in
    if result.success then
      throw "home-manager-unknown-option: a misspelt modules.* setting was accepted"
    else
      pkgs.writeText "home-manager-unknown-option" "rejected\n";

  # --- service-catalog -----------------------------------------------------------------------
  # One registry entry more renders one [[services]] more in the HyperMonitor config and widens
  # the attos-deck-agent allow-list of its owner by its units (status included); removing it
  # (the reverse) takes both away. Nothing in the HyperMonitor module names a service.
  catalogCheck =
    let
      registry = extra: {
        users.groups.agent = { };
        modules.attos-deck.agent = {
          enable = true;
          socketGroup = "agent";
        };
        modules.public-services = {
          "dash.${hostName}.example".hypermonitor = fixtures.services.hypermonitor // {
            enable = true;
            host = hostName;
            agents.${hostName}.socket = "/run/attos-deck-agent.sock";
          };
          "git.${hostName}.example".forgejo = fixtures.services.forgejo // {
            enable = true;
            host = hostName;
          };
        }
        // extra;
      };
      eval =
        extra:
        (nixos [
          nixosModule
          (registry extra)
        ]).config;
      summary = c: {
        services = map (svc: svc.id) c.modules.hypermonitor-settings.services;
        units = c.modules.attos-deck.agent.settings.units;
      };
      before = summary (eval { });
      after = summary (eval {
        "watch.${hostName}.example".jellyfin = fixtures.services.jellyfin // {
          enable = true;
          host = hostName;
        };
      });
      added = lib.subtractLists before.services after.services;
      addedUnits = lib.subtractLists (lib.attrNames before.units) (lib.attrNames after.units);
      expect = cond: message: if cond then true else throw "service-catalog: ${message}";
    in
    assert expect (
      before.services == [
        "dash.${hostName}.example"
        "git.${hostName}.example"
      ]
    ) "services ${builtins.toJSON before.services}";
    assert expect (
      added == [ "watch.${hostName}.example" ]
      && builtins.length after.services == builtins.length before.services + 1
    ) "one entry more did not add exactly one service: ${builtins.toJSON after.services}";
    assert expect (
      addedUnits == [ "jellyfin.service" ]
    ) "one entry more did not add its unit: ${builtins.toJSON addedUnits}";
    assert expect (
      after.units."jellyfin.service".allow == [
        "restart"
        "status"
      ]
    ) "allow ${builtins.toJSON after.units."jellyfin.service"}";
    assert expect (
      before.units."forgejo.service".allow == [
        "restart"
        "status"
      ]
      && before.units ? "hypermonitor.service"
    ) "allow-list before ${builtins.toJSON before.units}";
    pkgs.writeText "service-catalog" (builtins.toJSON { inherit before after; });

  # --- hypermonitor ingest --------------------------------------------------------------------
  # The ingest listener reaches the generated config with its peers, and the firewall opens it
  # for those peers on the bridge interface only; the bridge's config is checked at build time.
  ingestCheck =
    let
      c =
        (nixos [
          nixosModule
          {
            networking.nftables.enable = true;
            modules.public-services."dash.${hostName}.example".hypermonitor =
              fixtures.services.hypermonitor
              // {
                enable = true;
                host = hostName;
                ingestListen = "10.0.0.1:8651";
                ingestPeers = [ "10.0.0.13" ];
                ingestInterface = "br0";
                briefRetentionDays = 30;
              };
          }
        ]).config;
      settings = c.modules.hypermonitor-settings;
      rules = c.networking.firewall.extraInputRules;
      expect = cond: message: if cond then true else throw "hypermonitor-ingest: ${message}";
    in
    assert expect (
      settings.ingest_listen == "10.0.0.1:8651"
      && settings.ingest_peers == [ "10.0.0.13" ]
      && settings.brief.retention_days == 30
    ) "settings ${builtins.toJSON settings}";
    assert expect
      (lib.hasInfix ''iifname "br0" ip saddr 10.0.0.13 ip daddr 10.0.0.1 tcp dport 8651 accept'' rules)
      "rules ${rules}";
    pkgs.writeText "hypermonitor-ingest" rules;

  # --- hypermonitor power -----------------------------------------------------------------------
  # The host side of suspend/poweroff: two units the agent may only start (and read), and the
  # attos-jobs status linked next to the published host report; the dashboard side writes the
  # host's jobs URL into its config.
  powerCheck =
    let
      c =
        (nixos [
          nixosModule
          (enable "hypermonitor-power")
          fixtures.modules.hypermonitor-power
          {
            modules.public-services."dash.${hostName}.example".hypermonitor =
              fixtures.services.hypermonitor
              // {
                enable = true;
                host = hostName;
                hosts = [
                  {
                    name = "desk";
                    optional = true;
                    suspendUnit = "hypermonitor-suspend.service";
                    poweroffUnit = "hypermonitor-poweroff.service";
                    jobs = "http://192.0.2.10:9180/attos-jobs.json";
                  }
                ];
              };
          }
        ]).config;
      units = c.modules.attos-deck.agent.settings.units;
      svc = c.systemd.services;
      host = lib.head c.modules.hypermonitor-settings.hosts;
      expect = cond: message: if cond then true else throw "hypermonitor-power: ${message}";
    in
    assert expect (
      units."hypermonitor-suspend.service".allow == [
        "start"
        "status"
      ]
      &&
        units."hypermonitor-poweroff.service".allow == [
          "start"
          "status"
        ]
    ) "agent allow-list ${builtins.toJSON units}";
    assert expect (
      svc.hypermonitor-suspend.serviceConfig.Type == "exec"
      && svc.hypermonitor-poweroff.serviceConfig.Type == "exec"
      && (svc.hypermonitor-suspend.wantedBy or [ ]) == [ ]
    ) "units are started on request only";
    assert expect
      (lib.elem "L+ /var/lib/host-report-publish/attos-jobs.json - - - - /run/attos-jobs/status.json" c.systemd.tmpfiles.rules)
      "jobs status link";
    assert expect (
      host.jobs == "http://192.0.2.10:9180/attos-jobs.json"
      && host.suspend_unit == "hypermonitor-suspend.service"
    ) "dashboard host ${builtins.toJSON host}";
    pkgs.writeText "hypermonitor-power" (builtins.toJSON { inherit units host; });

  # --- hypermonitor bridge commands -------------------------------------------------------------
  # Without hermesPackage the Hermes home stays read-only; with it the unit may write it (the
  # Hermes CLI updates kanban.db) and Python may map writable executable memory.
  bridgeCommandsCheck =
    let
      unit =
        extra:
        (nixos [
          nixosModule
          (enable "hypermonitor-bridge")
          fixtures.modules.hypermonitor-bridge
          { modules.hypermonitor-bridge = extra; }
        ]).config.systemd.services.hypermonitor-bridge.serviceConfig;
      plain = unit { };
      commands = unit {
        hermesPackage = pkgs.hello;
        promptListen = "127.0.0.1:8652";
        chatUrl = "https://hermes.example/#/sessions/{session}";
      };
      expect = cond: message: if cond then true else throw "hypermonitor-bridge-commands: ${message}";
      pick = sc: { inherit (sc) ReadOnlyPaths ReadWritePaths MemoryDenyWriteExecute; };
    in
    assert expect (
      plain.ReadOnlyPaths == [ "/var/lib/hermes/.hermes" ]
      && plain.ReadWritePaths == [ ]
      && plain.MemoryDenyWriteExecute
    ) "read-only ${builtins.toJSON (pick plain)}";
    assert expect (
      commands.ReadOnlyPaths == [ ]
      && commands.ReadWritePaths == [ "/var/lib/hermes/.hermes" ]
      && !commands.MemoryDenyWriteExecute
    ) "commands ${builtins.toJSON (pick commands)}";
    pkgs.writeText "hypermonitor-bridge-commands" (
      builtins.toJSON {
        plain = pick plain;
        commands = pick commands;
      }
    );

  # --- attotube ---------------------------------------------------------------------------------
  # A public AttOTube owned by an existing account with the control socket and the manual
  # migration units, next to a Jellyfin that binds the downloads at their real path and no
  # longer pulls in ytdl-sub.
  attotubeCheck =
    let
      c =
        (nixos [
          nixosModule
          {
            users.users.media = {
              isSystemUser = true;
              group = "users";
            };
            users.groups.operators = { };
            modules.public-services."tube.${hostName}.example".attotube = fixtures.services.attotube // {
              enable = true;
              host = hostName;
              user = "media";
              group = "users";
              saveRoot = "/srv/media/attotube";
              trustedProxies = [ "10.0.0.1" ];
              jellyfinApiKeyFile = "/run/secrets/jellyfin-api-key";
              controlSocketGroup = "operators";
              migrateFrom = "/srv/media/ytdl-sub";
              migrateCookieFile = "/run/secrets/cookie.txt";
              migrateSubscriptions."My List" = "https://www.youtube.com/playlist?list=PL0000000000";
            };
            modules.public-services."watch.${hostName}.example".jellyfin = fixtures.services.jellyfin // {
              enable = true;
              host = hostName;
              mediaDir = null;
              mediaDirs = [ "/srv/media/attotube" ];
            };
          }
        ]).config;
      settings = c.modules.attotube-settings;
      svc = c.systemd.services;
      main = svc.attotube.serviceConfig;
      dry = svc.attotube-migrate-dry-run;
      apply = svc.attotube-migrate;
      jellyfin = svc.jellyfin.serviceConfig;
      expect = cond: message: if cond then true else throw "attotube: ${message}";
    in
    assert expect (
      settings.listen == "127.0.0.1:8660"
      && settings.public_origin == "https://tube.${hostName}.example"
      && settings.save_root == "/srv/media/attotube"
      && settings.control_socket == "/run/attotube/control.sock"
      && settings.jellyfin.api_key_file == "/run/credentials/attotube.service/jellyfin-api-key"
      && settings.auth.trusted_proxies == [ "10.0.0.1" ]
    ) "settings ${builtins.toJSON settings}";
    assert expect (
      main.User == "media"
      && main.Group == "users"
      &&
        main.ReadWritePaths == [
          "/srv/media/attotube"
          "/run/attotube"
        ]
      && !(main ? RuntimeDirectory)
      && !(main ? ExecStartPre)
      && (
        let
          d = c.systemd.tmpfiles.settings."10-attotube"."/run/attotube".d;
        in
        d.mode == "2750" && d.user == "media" && d.group == "operators"
      )
      && main.LoadCredential == [ "jellyfin-api-key:/run/secrets/jellyfin-api-key" ]
      && !(c.users.users ? attotube)
      && !(c.users.groups ? attotube)
    ) "service ${builtins.toJSON main}";
    assert expect
      (
        (dry.wantedBy or [ ]) == [ ]
        && (apply.wantedBy or [ ]) == [ ]
        && dry.serviceConfig.Type == "oneshot"
        && dry.serviceConfig.ReadWritePaths == [ "/srv/media" ]
        && !lib.hasInfix "--apply" dry.serviceConfig.ExecStart
        && lib.hasSuffix ''"--apply" --cookie-file %d/migrate-cookie'' apply.serviceConfig.ExecStart
        && lib.hasInfix ''"--subscription" "My List=https://www.youtube.com/playlist?list=PL0000000000"'' apply.serviceConfig.ExecStart
      )
      "migration ${
        builtins.toJSON {
          inherit (dry) serviceConfig;
          apply = apply.serviceConfig;
        }
      }";
    assert expect (
      lib.elem "/srv/media/attotube" jellyfin.BindReadOnlyPaths
      && !lib.any (lib.hasSuffix ":/ytdl-sub") jellyfin.BindReadOnlyPaths
      && !c.modules.ytdl-sub.enable
    ) "jellyfin ${builtins.toJSON jellyfin.BindReadOnlyPaths}";
    pkgs.writeText "attotube" (builtins.toJSON settings);

  # --- modules-disabled ---------------------------------------------------------------------
  summary =
    { config, options, ... }:
    let
      names = attrs: lib.attrNames attrs;
      # Read `enable` through the declared options and skip renamed/removed aliases (invisible
      # options): their config values warn, throw or abort when read.
      enabled =
        opts:
        lib.attrNames (
          lib.filterAttrs (
            _: o:
            let
              e = o.enable or null;
              r = builtins.tryEval (
                lib.isOption e && (e.visible or true) != false && e.isDefined && e.value == true
              );
            in
            builtins.isAttrs o && !lib.isOption o && r.success && r.value
          ) opts
        );
      fw = config.networking.firewall;
    in
    {
      systemPackages = lib.sort lib.lessThan (map lib.getName config.environment.systemPackages);
      systemdServices = names config.systemd.services;
      systemdSockets = names config.systemd.sockets;
      systemdTimers = names config.systemd.timers;
      userServices = names config.systemd.user.services;
      etc = names config.environment.etc;
      users = names config.users.users;
      groups = names config.users.groups;
      tcpPorts = map toString fw.allowedTCPPorts;
      udpPorts = map toString fw.allowedUDPPorts;
      tcpPortRanges = map builtins.toJSON fw.allowedTCPPortRanges;
      udpPortRanges = map builtins.toJSON fw.allowedUDPPortRanges;
      firewallInterfaces = names fw.interfaces;
      services = enabled options.services;
      programs = enabled options.programs;
    };

  # Differences that importing nixosModules.default causes on purpose, per summary key.
  allowed = { };

  disabledCheck =
    let
      plain = summary (nixos [ ]);
      withShared = summary shared;
      diff = lib.filterAttrs (_: d: d.added != [ ] || d.removed != [ ]) (
        lib.mapAttrs (
          key: values:
          let
            allow = allowed.${key} or [ ];
          in
          {
            added = lib.subtractLists (plain.${key} ++ allow) values;
            removed = lib.subtractLists (values ++ allow) plain.${key};
          }
        ) withShared
      );
    in
    if diff != { } then
      throw "modules-disabled: importing nixosModules.default with nothing enabled changed the system: ${builtins.toJSON diff}"
    else
      pkgs.writeText "modules-disabled" (builtins.toJSON withShared);
in
{
  modules-disabled = disabledCheck;
  service-catalog = catalogCheck;
  hypermonitor-ingest = ingestCheck;
  hypermonitor-power = powerCheck;
  hypermonitor-bridge-commands = bridgeCommandsCheck;
  attotube = attotubeCheck;
  home-manager-unknown-option = homeUnknownOption;
}
// moduleChecks
// homeChecks
