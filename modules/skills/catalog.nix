# Agent skills shared with Pi: skill name → source path.
{
  pkgs,
  lib,
  attopkgs,
}:
let
  inherit (import ./sources.nix { inherit pkgs; }) mattSkills vercelSkills ponytail;
  # context-mode ships Pi copies that call its Pi tools.
  contextModeSkill = name: "${attopkgs.context-mode}/lib/context-mode/pi/skills/${name}";
in
{
  pi-mermaid-studio = "${attopkgs.pi-mermaid-studio}/lib/pi-mermaid-studio/skills/mermaid";
  find-skills = "${vercelSkills}/skills/find-skills";
  grilling = "${mattSkills}/skills/productivity/grilling";
  improve-codebase-architecture = "${mattSkills}/skills/engineering/improve-codebase-architecture";
  ctx-upgrade = contextModeSkill "ctx-upgrade";
}
// lib.genAttrs [
  "ponytail"
  "ponytail-audit"
  "ponytail-debt"
  "ponytail-gain"
  "ponytail-help"
  "ponytail-review"
] (name: "${ponytail}/skills/${name}")
// lib.genAttrs [
  "ctx-doctor"
  "ctx-stats"
] contextModeSkill
