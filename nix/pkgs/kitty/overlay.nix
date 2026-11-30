# kitty with sixteen local patches, none of them upstream yet:
#
#   0001-0003  partial damage: kitty tells the compositor which rows changed
#              instead of damaging the whole surface on every frame, which
#              about halves compositor GPU time on a busy terminal. 0003 adds
#              the option `damage_tracking yes|no|log` (default yes; the
#              KITTY_DAMAGE environment variable overrides it).
#   0004       partial damage, two cases found on 0.51 where a changed frame
#              was presented without damage: a scrollbar that moved while
#              synchronized output had rendering paused, and the frame that
#              removes the last image.
#   0005       drag scroll past the window edge: wait for the rest of the
#              20 ms scroll interval, not for the time already passed.
#   0006       no repaint when the mouse moves within the URL it already
#              hovers.
#   0007       the scrollbar is drawn without the layers texture, so an
#              always-visible scrollbar costs no extra GPU time.
#   0008-0009  the UI drawn over the cells and the cursor trail are drawn
#              without the layers texture as well.
#   0010       rows are hashed with XXH3.
#   0011-0012  glfwGetBufferAge, and with it a redraw of only the part of
#              the window that changed.
#   0013       a progress bar damages only its track.
#   0014-0015  only the rows of cells that changed are uploaded to the GPU,
#              and only the rows the line buffer records as changed are
#              hashed to find them.
#   0016       removed working directory: a launch with no explicit directory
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
# The source follows the latest stable release through nvfetcher (see
# ./nvfetcher.toml), so it can be newer than the kitty in nixpkgs. The patches
# are rebased onto each release by hand: a release they do not apply to fails
# the bump workflow and the previous source stays. They stay until they are
# upstream.
final: prev: let
  inherit (prev) lib;
  source = (prev.callPackage ./_sources/generated.nix {}).kitty;
  # A tracked release has the tag ("v0.51.1") as its version; a source held at
  # a commit carries its release number in passthru.release instead.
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
        ./patches/0004-fix-report-scrollbar-moves-after-a-pause-and-removal.patch
        ./patches/0005-fix-render-wait-for-the-rest-of-the-drag-scroll-inte.patch
        ./patches/0006-fix-screen-do-not-repaint-when-the-mouse-moves-withi.patch
        ./patches/0007-perf-render-draw-the-scrollbar-without-the-layers-te.patch
        ./patches/0008-perf-render-draw-the-UI-over-the-cells-without-the-l.patch
        ./patches/0009-perf-render-draw-the-cursor-trail-without-the-layers.patch
        ./patches/0010-perf-damage-hash-rows-with-XXH3.patch
        ./patches/0011-feat-glfw-add-glfwGetBufferAge.patch
        ./patches/0012-perf-render-redraw-only-the-part-of-the-window-that-.patch
        ./patches/0013-perf-damage-damage-only-the-track-of-the-progress-ba.patch
        ./patches/0014-perf-render-upload-only-the-rows-of-cells-that-chang.patch
        ./patches/0015-perf-render-hash-only-the-rows-the-line-buffer-recor.patch
        ./patches/0016-fix-launch-when-kitty-s-working-directory-was-removed.patch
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
    # Patch 0016 can apply and compile yet never fire, so run the installed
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
