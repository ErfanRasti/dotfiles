{ pkgs, lib, ... }:
let
  # Merged into the files on every switch instead of linking them: Claude Code keeps
  # writing both (/config, permissions, its own state), so they must stay writable.
  # ~/.claude/settings.json: user settings.
  settings = {
    theme = "auto";
    # Claude installs any enabled plugin that's missing on its next start.
    # name -> GitHub repo
    extraKnownMarketplaces =
      lib.mapAttrs
        (_: repo: {
          source = {
            source = "github";
            inherit repo;
          };
        })
        {
          ecc = "affaan-m/everything-claude-code";
          emilkowalski = "emilkowalski/skills";
        };
    enabledPlugins = {
      "ecc@ecc" = true;
      "vibe-wise@anthropic-plugin-directory" = true;
      "emil@emilkowalski" = true;
    };
    pluginConfigs."ecc@ecc".options.hooks_enabled = true;
  };
  # ~/.claude.json: Claude's global state (login, projects, caches). Some options live
  # only here, not in settings.json.
  globalConfig = {
    # Open the agents view (background sessions list) when `claude` starts.
    defaultToAgentsView = true;
  };

  # `graphify update` re-execs python, which then can't import graphify ("No module named
  # graphify"). Give the child the package's own path too. Drop once
  # https://github.com/NixOS/nixpkgs/pull/576766 lands (harmless if left: same prefix twice).
  graphify = pkgs.graphify.overridePythonAttrs (old: {
    makeWrapperArgs = (old.makeWrapperArgs or [ ]) ++ [
      "--prefix"
      "PYTHONPATH"
      ":"
      "${placeholder "out"}/${pkgs.python3.sitePackages}:${pkgs.python3.pkgs.makePythonPath old.dependencies}"
    ];
  });

  merge = pkgs.writeShellScript "claude-config-merge" ''
    set -eu
    # $1: file, $2: JSON to merge in. Keeps every other key and the file's mode.
    file=$1
    # A dangling link (e.g. an old stow link) would make the write below land in its target.
    if [ -L "$file" ] && [ ! -e "$file" ]; then rm "$file"; fi
    mkdir -p "$(dirname "$file")"
    [ -s "$file" ] || { (umask 077; echo '{}' > "$file"); }
    tmp=$(mktemp "$file.XXXXXX")
    if ${lib.getExe pkgs.jq} --argjson add "$2" '. * $add' "$file" > "$tmp"; then
      chmod --reference="$file" "$tmp" && mv "$tmp" "$file"
    else
      rm -f "$tmp"; exit 1
    fi
  '';
in
{
  # graphify: code/docs -> queryable knowledge graph, exposed to Claude as a skill.
  home.packages = [ graphify ];

  # `graphify install` copies its skill to ~/.claude/skills/graphify and registers it in
  # ~/.claude/CLAUDE.md. Idempotent; rerun each switch so the skill tracks the package.
  home.activation.graphify = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run --quiet ${lib.getExe graphify} install \
      || warnEcho "graphify: install for Claude Code failed, skipping"
  '';

  home.activation.claudeConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run ${merge} "$HOME/.claude/settings.json" ${lib.escapeShellArg (builtins.toJSON settings)} \
      || warnEcho "claude: failed to update ~/.claude/settings.json, skipping"
    run ${merge} "$HOME/.claude.json" ${lib.escapeShellArg (builtins.toJSON globalConfig)} \
      || warnEcho "claude: failed to update ~/.claude.json, skipping"
  '';
}
