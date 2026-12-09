{
  osConfig,
  lib,
  pkgs,
  attopkgs,
  ...
}:
let
  cfg = osConfig.modules.skills;
  catalog = import ./catalog.nix { inherit pkgs lib attopkgs; };
in
{
  # Pi discovers skills in ~/.agents/skills.
  config = lib.mkIf (cfg.enable && osConfig.modules.pi.enable) {
    home.file = lib.mapAttrs' (
      name: source: lib.nameValuePair ".agents/skills/${name}" { source = lib.mkDefault source; }
    ) (lib.filterAttrs (name: _: cfg.${name}.enable) catalog);
  };
}
