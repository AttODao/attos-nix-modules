# One entry of `models`: a MODEL string (Strata's default family) or { family; model; settings; }.
{ lib }:
rec {
  family = entry: if builtins.isString entry then null else entry.family;
  model = entry: if builtins.isString entry then entry else entry.model;
  settings = entry: if builtins.isString entry then [ ] else entry.settings;
  # Stable id: the session menu, `strata-headless start <id>`, the wake control API and the catalog variant.
  id = entry: if family entry == null then model entry else "${family entry}-${model entry}";
  unitName =
    entry: "strata-headless-${lib.toLower (lib.replaceStrings [ "_" "." ] [ "-" "-" ] (id entry))}";
}
