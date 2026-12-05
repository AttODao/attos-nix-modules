{
  config,
  lib,
  ps,
  ...
}:
let
  inherit (lib) mkOption types;
  s = ps.select config "attotube";
  cfg = s.cfg;
  url = types.strMatching "https?://[^[:space:]]+";
  # One path component below saveRoot (the server's library_folders rule).
  folder = types.strMatching "[^/.[:cntrl:]][^/[:cntrl:]]*";

  serviceOptions = ps.common "AttOTube video downloader (server and web UI)" // {
    package = mkOption {
      type = types.nullOr types.package;
      default = null;
      description = "AttOTube package (bin/attotube and share/attotube/ui); null uses attopkgs.attotube.";
    };
    saveRoot = ps.pathOption "Root of the downloads (`save_root`); created with `libraryFolders` below it, owned by `user`:`group`, and written by the service only there. Required when deployed locally.";
    libraryFolders = mkOption {
      type = types.listOf folder;
      default = [
        "YouTube"
        "Twitch"
        "niconico"
      ];
      description = "Folders created below saveRoot (0755, `user`:`group`) and offered as destinations until the Jellyfin library list has been read once (`library_folders`).";
    };
    user = mkOption {
      type = types.nonEmptyStr;
      default = "attotube";
      description = "Account running the service and owning the state directory and saveRoot; the system user is created only for the default name, any other account is the consumer's.";
    };
    group = mkOption {
      type = types.nonEmptyStr;
      default = "attotube";
      description = "Primary group of the service; created only for the default name.";
    };
    stateDirectory = mkOption {
      type = types.strMatching "[a-z][a-z0-9-]*";
      default = "attotube";
      description = "Name of the state directory under /var/lib (0700: SQLite database, cookies, API key, updated yt-dlp copies).";
    };
    trustedProxies = mkOption {
      type = types.listOf types.nonEmptyStr;
      default = [ ];
      example = [ "10.0.0.1" ];
      description = "Peers (plain IP addresses) whose rightmost X-Forwarded-For names the client for the login attempt limit; list the gateway (Traefik) address of a public deployment.";
    };
    sessionIdleHours = mkOption {
      type = types.nullOr types.ints.positive;
      default = null;
      description = "Hours without a request after which a login session ends; null keeps the server default (168).";
    };
    sessionMaxDays = mkOption {
      type = types.nullOr types.ints.positive;
      default = null;
      description = "Days after login at which a session ends; null keeps the server default (30).";
    };
    jellyfinUrl = mkOption {
      type = url;
      default = "http://127.0.0.1:8096";
      description = "Jellyfin base URL the server calls (library list, refresh after downloads); the web UI can change it later.";
    };
    jellyfinWebUrl = mkOption {
      type = types.nullOr url;
      default = null;
      description = "Public Jellyfin URL behind the \"open in Jellyfin\" button; null hides the button.";
    };
    jellyfinApiKeyFile = ps.pathOption "Runtime file with a Jellyfin API key, passed with LoadCredential (never copied into the Nix store); it takes precedence over a key entered in the web UI. null leaves the key to the web UI.";
    jellyfinPathMap = mkOption {
      type = types.listOf (
        types.submodule {
          options = {
            jellyfin = mkOption {
              type = ps.absolutePath;
              description = "Path as Jellyfin sees it.";
            };
            host = mkOption {
              type = ps.absolutePath;
              description = "The same directory on this host.";
            };
          };
        }
      );
      default = [ ];
      description = "Prefix translations for library paths Jellyfin sees at another place (`jellyfin.path_map`); empty when Jellyfin binds the media at the same path (`modules.jellyfin` `mediaDirs`).";
    };
    ytdlpPackage = mkOption {
      type = types.nullOr types.package;
      default = null;
      description = "yt-dlp bundled with the service; its dependencies (with optional-dependencies.default, which holds yt-dlp-ejs) form the Python that runs self-updated copies. null uses the host's pkgs.yt-dlp.";
    };
    selfUpdate = mkOption {
      type = types.bool;
      default = true;
      description = "Fetch newer official yt-dlp releases (zipapp, SHA-256 checked) into the state directory and use them when newer than the bundled one; needs HTTPS to GitHub.";
    };
    ytdlpExtraArgs = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [
        "--extractor-args"
        "youtube:player_client=web_safari"
      ];
      description = "Arguments added to every yt-dlp call.";
    };
    controlSocketGroup = mkOption {
      type = types.nullOr types.nonEmptyStr;
      default = null;
      description = "Group allowed to use the control socket /run/attotube/control.sock (`attotube ctl --config /etc/attotube/config.toml`: status, add, check, queue, refresh); null creates no socket. The group must exist.";
    };
    migrateFrom = ps.pathOption "ytdl-sub output root (with YouTube/ and Twitch/) to move into AttOTube: creates attotube-migrate-dry-run.service and attotube-migrate.service, started by hand only. It must be on the same file system as saveRoot; the units may write their common parent directory.";
    migrateCookieFile = ps.pathOption "Runtime YouTube cookie file imported by the migration units (LoadCredential); needs migrateFrom.";
    migrateSubscriptions = mkOption {
      type = types.attrsOf url;
      default = { };
      example = {
        "My Playlist" = "https://www.youtube.com/playlist?list=PL0000000000";
      };
      description = "Subscriptions the migration creates, by ytdl-sub folder name (`--subscription <folder>=<url>`); needs migrateFrom. YouTube channels must be given as /channel/UC… URLs.";
    };
  };
in
{
  imports = [
    ./nixos.nix
    ./catalog.nix
  ];

  options.modules = ps.moduleOptions "attotube" serviceOptions // {
    attotube-settings = mkOption {
      type = types.attrs;
      default = { };
      internal = true;
      description = "The generated config.toml as an attribute set (read by the evaluation tests).";
    };
  };

  config.assertions =
    s.assertions
    ++ lib.optionals s.enabled [
      {
        assertion = lib.allUnique cfg.libraryFolders;
        message = "attotube.libraryFolders must not repeat a name.";
      }
      {
        assertion =
          cfg.migrateFrom != null || (cfg.migrateCookieFile == null && cfg.migrateSubscriptions == { });
        message = "attotube.migrateCookieFile and migrateSubscriptions need migrateFrom.";
      }
      {
        assertion = lib.all (name: builtins.match "[^=[:cntrl:]]+" name != null) (
          lib.attrNames cfg.migrateSubscriptions
        );
        message = "attotube.migrateSubscriptions: folder names cannot contain '=' or control characters.";
      }
      {
        assertion = cfg.controlSocketGroup == null || config.users.groups ? ${cfg.controlSocketGroup};
        message = "attotube.controlSocketGroup names a group that does not exist.";
      }
    ];
}
