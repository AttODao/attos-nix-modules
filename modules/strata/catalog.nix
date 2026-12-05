# What HyperMonitor shows for this kind and the attos-deck-agent may run (modules.service-catalog).
{ lib, ... }:
{
  # One headless unit per model (nixos.nix); starting picks the model, at most one runs.
  modules.service-catalog.kinds.strata =
    { cfg, ... }:
    let
      m = import ./lib.nix { inherit lib; };
    in
    {
      title = "Strata";
      ops = [
        "start"
        "stop"
        "restart"
      ];
      probe = "/health";
      variants = map (entry: {
        id = lib.toLower (m.id entry);
        label = lib.toLower (m.id entry);
        unit = "${m.unitName entry}.service";
      }) cfg.models;
    };
}
