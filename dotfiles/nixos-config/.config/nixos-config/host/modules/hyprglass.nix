# HyprGlass: Liquid Glass window/layer effect for Hyprland (https://github.com/hyprnux/hyprglass).
# Not in nixpkgs, so instead of compiling it this uses upstream's prebuilt hyprglass.so from the
# latest GitHub release (flake input `hyprglass`, moved by `nix flake update`). Upstream builds each
# release against one Hyprland commit; a plugin built for another commit is refused by Hyprland, so
# when the release and this system's Hyprland disagree nothing is installed (plugins.lua then skips
# hyprglass) until a matching release comes out or nixpkgs catches up.
{
  runCommandLocal,
  hyprland,
  src,
}:
runCommandLocal "hyprglass-prebuilt" { pname = "hyprglass"; }
  ''
    # The download stays referenced (symlinks, no copy) so GC can't drop it: the lock points at
    # the moving "latest" URL, and a re-download after a new release would fail its hash check.
    mkdir -p $out/lib
    ln -s ${src} $out/release.so
    want=$(sed -n 's/^#define GIT_COMMIT_HASH *"\([0-9a-f]*\)".*/\1/p' ${hyprland.dev}/include/hyprland/src/version.h)
    if grep -qaF "$want" ${src}; then
      ln -s ${src} $out/lib/libhyprglass.so
    else
      echo "hyprglass: latest release is not built for Hyprland $want; skipping it" >&2
    fi
''
