{
  config,
  lib,
  pkgs,
  attopkgs,
  ...
}:
let
  catalog = import ./catalog.nix { inherit pkgs lib attopkgs; };
in
{
  options.modules.skills = {
    enable = lib.mkEnableOption "shared agent skills for Pi";
  }
  // lib.mapAttrs (name: _: {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Install the shared skill ${name} for Pi when modules.pi is enabled.";
    };
  }) catalog;

  config = lib.mkIf config.modules.skills.enable {
    home-manager.sharedModules = [ ./home.nix ];
  };
}
