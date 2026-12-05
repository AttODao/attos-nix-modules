{
  osConfig,
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.discord;
  settingsFile = "${config.xdg.configHome}/${cfg.configName}/settings.json";
  managedSettings = (pkgs.formats.json { }).generate "discord-settings" cfg.settings;
  jq = lib.getExe pkgs.jq;

  # Discord 1.0.171 removed the legacy module updater, and its new host loads the bundled
  # modules only when build_info.json sets disableUpdater and localModulesRoot; without them
  # it quits at startup with "Cannot find module 'discord_desktop_core'". Backport of
  # nixpkgs#596428; it is skipped automatically once the locked nixpkgs carries that fix.
  upstreamFixed = lib.hasInfix "localModulesRoot" (pkgs.discord.unwrappedDiscord.postInstall or "");
  discord =
    if upstreamFixed then
      pkgs.discord
    else
      pkgs.discord.override {
        unwrappedDiscord = pkgs.discord.unwrappedDiscord.overrideAttrs (old: {
          nativeBuildInputs = old.nativeBuildInputs ++ [ pkgs.jq ];
          postInstall = (old.postInstall or "") + ''
            for app in $out/opt/*/; do
              jq --arg root "''${app}modules" '. + { disableUpdater: true, localModulesRoot: $root }' \
                "$app/resources/build_info.json" > build_info.json
              install -m444 build_info.json "$app/resources/build_info.json"
            done
          '';
        });
      };
in
{
  config = lib.mkIf osConfig.modules.discord.enable {
    programs.discord = {
      enable = true;
      package = lib.mkDefault discord;
    };

    # Discord rewrites settings.json with its own keys, replacing the read-only link from
    # programs.discord; the next activation then backs it up and fails once a backup exists.
    # Merge the declared keys into Discord's mutable file instead of linking it.
    home.file.${settingsFile}.enable = false;
    home.activation.discordSettings = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      settings=${lib.escapeShellArg settingsFile}
      run mkdir -p "$(dirname "$settings")"
      if [ -L "$settings" ]; then run rm "$settings"; fi
      if [ -s "$settings" ] && current=$(${jq} -e 'objects' "$settings" 2>/dev/null); then
        merged=$(printf '%s' "$current" | ${jq} --slurpfile managed ${managedSettings} '. * $managed[0]')
      else
        merged=$(${jq} . ${managedSettings})
      fi
      if [ "$merged" != "$(cat "$settings" 2>/dev/null)" ]; then
        if [ -n "''${DRY_RUN:-}" ]; then
          echo "would update $settings"
        else
          tmp=$(mktemp "$settings.XXXXXX")
          printf '%s\n' "$merged" > "$tmp"
          mv -f "$tmp" "$settings"
        fi
      fi
    '';

    systemd.user.services.discord = config.lib.attos.graphicalAppService {
      description = "Discord desktop client";
      exec = "${cfg.package}/bin/discord --start-minimized";
      wantsFcitx = true;
      restartSec = 3;
    };
  };
}
