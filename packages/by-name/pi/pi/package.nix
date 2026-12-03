{
  pi-coding-agent,
  fetchFromGitHub,
  fetchurl,
  fetchNpmDeps,
}:
# Remove this override once the pinned nixpkgs provides Pi >= 1.3.0.
pi-coding-agent.overrideAttrs (
  finalAttrs: previousAttrs: {
    version = "1.8.0";

    src = fetchFromGitHub {
      owner = "earendil-works";
      repo = "pi";
      tag = "v${finalAttrs.version}";
      hash = "sha256-2ED0qTKjbaIRfHq5Y8Rj72gGQHsTWwtDz3/cT5MwHc0=";
    };

    npmDepsHash = "sha256-Sl3iRL7kaEJZ7zOJV1iZarUYyw0wqAD+VrmXWK0mmC8=";
    npmDeps = fetchNpmDeps {
      name = "pi-coding-agent-${finalAttrs.version}-npm-deps";
      inherit (finalAttrs) src;
      hash = finalAttrs.npmDepsHash;
    };

    modelData = fetchurl {
      url = "https://registry.npmjs.org/@earendil-works/pi-ai/-/pi-ai-${finalAttrs.version}.tgz";
      hash = "sha256-X4sAL/Djj9e21GN8S8BmC6XQuDNQIBMmOCf9n0COvLw=";
    };

    buildPhase = ''
      runHook preBuild
      npm run build:offline
      runHook postBuild
    '';

    # The base recipe's workspace list follows its own Pi release, so replace it
    # with the runtime workspaces of this version instead of appending to it.
    postInstall = ''
      nm="$out/lib/node_modules/pi-monorepo/node_modules"
      for ws in chord:chord pi-ai:ai pi-agent-core:agent pi-codemode:codemode \
                pi-durable:durable pi-env:env pi-mcp:mcp pi-telemetry:telemetry pi-tui:tui; do
        IFS=: read -r pkg src <<< "$ws"
        rm "$nm/@earendil-works/$pkg"
        cp -r "packages/$src" "$nm/@earendil-works/$pkg"
      done
      # Remaining workspace links (packages/*, and the private apps/* that the
      # coding agent does not depend on) point into the build directory.
      find "$nm" -type l \( -lname '*/packages/*' -o -lname '*/apps/*' \) -delete
      find "$nm/.bin" -xtype l -delete
    '';
    postInstallCheck = (previousAttrs.postInstallCheck or "") + ''
      (
        cd "$out/lib/node_modules/pi-monorepo"
        node --input-type=module -e 'await import("@earendil-works/pi-codemode/declarations"); await import("@earendil-works/pi-mcp");'
      )
    '';

    meta = previousAttrs.meta // {
      changelog = "https://github.com/earendil-works/pi/blob/v${finalAttrs.version}/packages/coding-agent/CHANGELOG.md";
    };
  }
)
