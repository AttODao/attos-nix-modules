# What HyperMonitor shows for this kind and the attos-deck-agent may run (modules.service-catalog).
{ ... }:
{
  modules.service-catalog.kinds.attotube = _: {
    title = "AttOTube";
    units = [ "attotube.service" ];
    probe = "/api/v1/health";
  };
}
