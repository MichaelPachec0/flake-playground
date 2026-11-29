# kitty with four local patches, none of them upstream yet:
#
#   0001-0003  partial damage: kitty tells the compositor which rows changed
#              instead of damaging the whole surface on every frame, which
#              about halves compositor GPU time on a busy terminal. 0003 adds
#              the option `damage_tracking yes|no|log` (default yes; the
#              KITTY_DAMAGE environment variable overrides it).
#   0004       removed working directory: a launch with no explicit directory
#              reads kitty's own working directory in Child.__init__. If that
#              directory was removed after kitty started, the lookup raised
#              FileNotFoundError and every such launch failed. The patch
#              falls back to the home directory, as kitty_main() already does
#              at startup.
#
# Opt-in (not part of overlays.default): it rebuilds kitty from source, and it
# needs a nixpkgs whose kitty expression exposes `goModules` and that has
# buildGo126Module, which today means nixos-unstable.
#
# The source is pinned in ./nvfetcher.toml (see there for why it is a commit
# and not a tag, and why it is 0.50.0). Drop the pin, and return to nixpkgs'
# own src, once the patches are rebased onto the release nixpkgs ships. The
# patches stay until they are upstream.
final: prev: let
  inherit (prev) lib;
  source = (prev.callPackage ./_sources/generated.nix {}).kitty;
  # A pinned commit carries its release number in passthru.release; a tracked
  # release has the tag ("v0.50.0") as its version.
  version = source.release or (lib.removePrefix "v" source.version);
in {
  kitty = prev.kitty.overrideAttrs (old: {
    inherit version;
    inherit (source) src;
    # The patches nixpkgs itself carries all apply to this source, so keep
    # them and append ours in apply order.
    patches =
      (old.patches or [])
      ++ [
        ./patches/0001-feat-glfw-add-glfwSwapBuffersWithDamage.patch
        ./patches/0002-feat-report-partial-damage-to-the-compositor.patch
        ./patches/0003-feat-add-damage_tracking-option.patch
        ./patches/0004-fix-launch-when-kitty-s-working-directory-was-removed.patch
      ];
    # The vendored Go modules are a fixed-output derivation of their own:
    # go.mod differs from the kitty in nixpkgs, so nixpkgs' vendorHash does not
    # fit. nvfetcher cannot compute this hash; it lives in ./go-modules.hash
    # and the bump workflow recomputes it when go.mod moves.
    goModules =
      (prev.buildGo126Module {
        pname = "kitty-go-modules";
        inherit version;
        inherit (source) src;
        vendorHash = lib.fileContents ./go-modules.hash;
      }).goModules;
    # Patch 0004 can apply and compile yet never fire, so run the installed
    # Child from a working directory that no longer exists. nixpkgs' Python
    # builder runs kitty's test suite as the install check and calls this hook
    # at its end, so the suite still runs and the kitty under test is the
    # installed one.
    postCheck =
      (old.postCheck or "")
      + ''
        echo "[kitty] launch from a removed working directory..."
        HOME=$TMPDIR "$out/bin/kitty" +launch ${./tests/removed-cwd.py}
      '';
  });
}
