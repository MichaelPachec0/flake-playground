# flake-playground

A personal Nix flake that packages software missing from (or newer than) nixpkgs,
together with the NixOS modules, home-manager modules, overlays, and custom
neovim plugins used by the author's `nix-config`. It is a staging area: things
are built and exercised here, then consumed elsewhere by adding this flake as an
input and `follows`-ing nixpkgs.

Everything targets `x86_64-linux` and is built with `allowUnfree = true`.

## Branch strategy

| Branch          | `nixpkgs` input  | neovim |
|-----------------|------------------|--------|
| `main`/`master` | `nixos-unstable` | 0.12+  |
| `stable`        | `nixos-25.11`    | 0.11.x |

The only intended difference between the branches is the `nixpkgs.url` line in
`flake.nix` (and the resulting `flake.lock`). Develop on `main`, then merge into
`stable`, keeping the pin as the sole divergence.

The split matters because neovim 0.12 moved treesitter into core and removed Lua
APIs that 0.11 still provides. The packaged NvChad set tracks NvChad's stable
branches and is gated on building and booting on 0.12; see
`nix/pkgs/nvchad/NOTES.md` for the full 0.11 -> 0.12 story and the tracking
rationale.

## Inputs

- `nixpkgs` - `nixos-unstable` on `main`, `nixos-25.11` on `stable`.
- `flake-utils`.
- `pyproject-nix` - builds the Python projects below straight from their
  `pyproject.toml`; `follows` nixpkgs.
- `cspell-dicts` (`flake = false`) - dictionary source tree consumed by the
  cspell home-manager module.

## Outputs

### `packages.x86_64-linux`

Build any with `nix build .#<attr>`.

| Attr | Description |
|------|-------------|
| `linux-show-player` | FrancescoCeruti/linux-show-player 0.6.5, a Qt5/GStreamer cue player for stage productions. Built from source as a `buildPythonApplication`; the runtime Python deps not in nixpkgs are packaged inline (JACK-Client pinned to the absolute `libjack` path, pyalsa, the FrancescoCeruti `pyliblo3` fork that keeps the `liblo` module name, and qdigitalmeter). |
| `cynthion` | Great Scott Gadgets Cynthion 0.1.8, a USB analysis/development tool. `buildPythonApplication` that bundles the amaranth / luna-usb / luna-soc / apollo-fpga / usb-protocol deps at specific versions. On unstable it relaxes the `pygreat` bound (cynthion pins `~=2024.0`; unstable ships 2026.x). |
| `memtimings-linux` | Connor-GH/MemTimings-Linux, a small C program that reads DDR memory timings on Ryzen Zen2+ CPUs. Patched so its inline-asm `shll %ecx, %edx` uses `%cl` (newer binutils rejects the register form). |
| `ryzen-monitor-ng` | plasmin/ryzen_monitor_ng (fork), reads Ryzen SMU telemetry exposed by the `ryzen_smu` kernel driver. Vendors a forked `ryzen_smu` lib (adds Matisse support) and search-replaces a renamed enum prefix. |
| `ursh` | day50-dev/ursh, a Go CLI (the `/cli` subtree; `buildGoModule`). |
| `urchin` | The Python component of day50-dev/ursh (the `/urchin` subtree), built from `pyproject.toml` via pyproject-nix. |
| `llcat` | day50-dev/llcat v0.13.19, a Python package built via pyproject-nix. |
| `arduino-flasher-cli` | arduino/arduino-flasher-cli v0.5.3, Arduino's CLI for downloading and flashing Debian images onto UNO Q boards (`buildGoModule`). Upstream's build downloads a prebuilt static qdl from a GitHub release into the tree for a `//go:embed`; here `preBuild` installs the `qdl-arduino` build into that same path instead, so nothing is fetched outside the fixed-output vendor derivation. |
| `qdl-arduino` | linux-msm/qdl v2.4, the exact revision `arduino-flasher-cli` embeds (upstream ships arduino/qdl-packing `v2.4-26`, which is plain qdl v2.4 plus a `--static` LDFLAGS patch that a store path does not need). Deliberately not nixpkgs' `qdl` 2.7.1: flasher-cli drives qdl with a fixed argv and screen-scrapes its log lines, so the version is pinned to what upstream tests against. v2.4 predates qdl's move to meson, so this is the plain Makefile build. |
| `nvchad`, `nvchad-ui`, `base46`, `minty`, `volt`, `menu` | The NvChad neovim plugin set: core on the `v2.5` branch, `ui`/`base46` on `v3.0`, plus the nvzone plugins (`volt`, `minty`, `menu`). Each tracks its stable branch via nvfetcher (bumped daily, gated on the checks). The `nvchad` package replaces NvChad's `nvim-treesitter-legacy` dependency with the new `nvim-treesitter` (which core v2.5 requires) and carries small nixpkgs-name patches. See `nix/pkgs/nvchad/NOTES.md`. |

`affine-server` isn't in the table above (it's sourced from the `playground`
set, see below) but is exposed directly at `packages.x86_64-linux.affine-server`
for `nix build .#affine-server`. It patches a ~1-2 GB upstream OCI image, so -
like `windscribe` - it's deliberately kept out of the `packages`/`default` CI
check aggregates while staying buildable on demand; `nixosModules.affine`
uses it as `services.affine.package`'s default.

`pingvin-share-x` and `pingvin-share-x-beta` also come from the `playground`
set, exposed at `packages.x86_64-linux.pingvin-share-x{,-beta}`. Both build
a fork of pingvin-share (self-hosted file sharing) from source with
`buildNpmPackage` (NestJS backend + Next.js frontend), a version-matched
Prisma 6.6 engine, and a sharp build rebuilt from source against nixpkgs'
`vips`. `pingvin-share-x` tracks stable (the module's default);
`pingvin-share-x-beta` tracks the v2 beta channel. Like `affine-server`,
kept out of the `packages`/`default` CI aggregates but buildable on demand.
`nixosModules.pingvin-share` defaults `services.pingvin-share-x.package` to
`pingvin-share-x`; set it to `pingvin-share-x-beta` for the beta channel.

### `legacyPackages.x86_64-linux.vimPlugins`

A nested set of roughly thirty neovim plugins migrated from `nix-config` that are
not in nixpkgs (or are tracked at a newer commit). Sources are tracked by
nvfetcher (`nix/pkgs/vimPlugins/nvfetcher.toml` -> `_sources/`), each following
the latest commit on its upstream default branch. Only the per-plugin build
metadata - dependencies, skipped require-check modules, patches, build phases -
lives in `nix/pkgs/vimPlugins/default.nix`. Attribute names match `nix-config`'s
old overlay, so the `vimPlugins` overlay below is a drop-in replacement.

One exception: `nvim-treesitter-context` is *not* nvfetcher-tracked. It is
nixpkgs' plugin re-exported with a local patch
(`nix/pkgs/vimPlugins/patches/treesitter-context-include-visible.patch`, adding
an `include_visible` option), so it follows the flake's nixpkgs pin instead of
upstream HEAD - a context-sensitive patch would otherwise break on an arbitrary
daily source bump. The attribute deliberately shadows the nixpkgs one, so
configs using the stock name get the patched build.

Build one with `nix build .#legacyPackages.x86_64-linux.vimPlugins.<name>`.

### `legacyPackages.x86_64-linux.playground`

A nested set of third-party packages we want at their latest upstream commit
rather than the (often stale) nixpkgs revision. Same nvfetcher arrangement as
`vimPlugins`: sources are tracked in `nix/pkgs/playground/nvfetcher.toml` ->
`_sources/`, and per-package build metadata lives next to
`nix/pkgs/playground/default.nix`.

- `workstyle` - pierrechevalier83/workstyle, "workspaces with style" for sway/i3
  (nixpkgs pins a 2023 revision; this tracks the default branch). Built with
  `buildRustPackage`; crates.io deps resolve from upstream's `Cargo.lock`
  (`cargoLock.lockFile`) so a source bump needs no `cargoHash`, and only the
  `swayipc-rs` git dependency carries a pinned `outputHashes` entry.
- `affine-server` - the self-hosted AFFiNE server (`toeverything/affine` ghcr
  image, nvfetcher-pinned by digest). Built Path B: the OCI image is unpacked
  and `autoPatchelf`-ed into a native `node dist/main.js` bundle, no container
  runtime required. Pulls a ~1-2 GB image at build time, so it's excluded from
  the `playground`/`default` CI checks; build on demand with
  `nix build .#affine-server`. Backs the `services.affine` NixOS module below.
- `pingvin-share-x` / `pingvin-share-x-beta` - a from-source build of a fork
  of pingvin-share (self-hosted file sharing). NestJS backend + Next.js
  frontend, compiled with `buildNpmPackage`, against a version-matched
  Prisma 6.6 engine (a fixed-output derivation) and a sharp build rebuilt
  from source against nixpkgs' `vips` (upstream's prebuilt sharp segfaults
  on load). `pingvin-share-x` tracks stable; `pingvin-share-x-beta` tracks
  the v2 beta channel. Excluded from the `playground`/`default` CI checks;
  build on demand with `nix build .#pingvin-share-x` (or
  `.#pingvin-share-x-beta`). Backs the `services.pingvin-share-x` NixOS
  module below, stable as the module's default.
- `freebuff` - Codebuff's coding-agent CLI, from the upstream prebuilt release
  tarballs. Upstream ships an `npx freebuff` launcher that self-downloads the
  real binary at runtime; that pins nothing, so the launcher is skipped and the
  binary it would fetch is pinned instead. nvfetcher 0.8.0 has no npm version
  source, so the version is scraped off `registry.npmjs.org/freebuff/latest`
  (`src.webpage`) while the binary comes from the
  `CodebuffAI/codebuff-community` GitHub release (`fetch.url`). Releases are
  per-target tarballs, so there is **one nvfetcher entry per platform**
  (`freebuff-linux-x64`, `freebuff-linux-arm64`, `freebuff-darwin-arm64`) and
  `default.nix` picks the one matching `stdenv.hostPlatform`; an untracked
  platform fails with a pointed error rather than silently building the wrong
  arch. Also exposed as `packages.{x86_64-linux,aarch64-linux}.freebuff`.
  Upstream's `darwin-x64` and non-AVX2 `-baseline` assets are not tracked - see
  the comment in `nvfetcher.toml` for adding them.

Build one with `nix build .#legacyPackages.x86_64-linux.playground.<name>`.

### `checks.x86_64-linux`

- `packages` - a `linkFarm` of every first-class package in
  `packages.x86_64-linux`. A package that fails to build fails the check.
- `vimplugins` - a `linkFarm` of every custom plugin. Each plugin runs
  `buildVimPlugin`'s `nvim-require-check` at build time, so a plugin whose Lua
  modules no longer load fails the build.
- `playground` - a `linkFarm` of every `playground` package, so a source bump
  that no longer builds fails the build.
- `nvim-loads` - boots a headless neovim with the whole set on the packpath (the
  NvChad plugins, a representative slice of the runtime plugins the nvchad module
  ships, and every custom plugin) and `pcall(require)`s the framework modules.
  This catches breakage that only appears when the set is loaded together:
  startup-script errors, removed APIs after a source bump, version conflicts.
- `nvchad-deps` - reads the packaged NvChad lazy specs (core's
  `lua/nvchad/plugins/init.lua` and ui's opt-in blink spec) and fails if any
  plugin they name is missing from the nvchad home-manager module's lazy.nvim
  packdir (which would make lazy.nvim try to download it at runtime), or if two
  different plugins share a packdir name. Eval-only on the module side.
- `nvchad-completion` - boots lazy.nvim headless on the module's packdir with
  each `programs.nvchad.completion` value and asserts the right engine is
  resolved and loads, and that no resolved plugin is missing from the packdir.
- `nixos-cynthion`, `nixos-realsense`, `nixos-zsa`, `nixos-hyprpolkitagent`,
  `nixos-tuwunel`, `nixos-affine` - *evaluate* the resulting NixOS system with
  each module enabled. These catch option-name typos, missing references, and
  structural breakage without building the full system closure. `affine`'s
  package build is heavy (see `packages.x86_64-linux` above), so this check
  only evaluates the module - it does not build `affine-server`.
- `hm-nvchad`, `hm-cspell` - the same, for the home-manager modules.
- `default` - all of the above. CI builds this.

### `overlays`

- `playground` (also `default`) - exposes the packages under `pkgs.playground.*`:
  `linux-show-player`, `cynthion`, `ryzen-monitor-ng`, `ursh`, `urchin`, `llcat`,
  `nvchad` (the full set, i.e.
  `pkgs.playground.nvchad.{nvchad,nvchad-ui,base46,minty,volt,menu,all}`), and the
  nvfetcher-tracked latest-upstream packages (`workstyle`).
- `vimPlugins` - merges the custom plugins into `pkgs.vimPlugins`, so
  `pkgs.vimPlugins.<name>` resolves for consumers. This is the drop-in for
  `nix-config`'s old `local` overlay.
- `kitty` - replaces `pkgs.kitty` with the latest stable kitty release (tracked by
  nvfetcher, bumped weekly by `update-kitty.yml`) carrying sixteen local
  patches: partial damage reporting to the compositor (option
  `damage_tracking yes|no|log`), fixes for needless repaints and redraws, and a fix
  for launches after kitty's working directory was removed. Opt-in, not part of `default`: it rebuilds kitty from
  source and needs a nixpkgs-unstable with `buildGo126Module`. Also available
  as `packages.{x86_64,aarch64}-linux.kitty`; built by `update-kitty.yml`, not
  by the CI gate.

### `nixosModules`

| Module | Option(s) | Effect |
|--------|-----------|--------|
| `cynthion` | `hardware.cynthion.enable` | Installs `uaccess` udev rules for Cynthion/Apollo USB hardware and the `cynthion` CLI built with `nixosInstall = true`. |
| `realsense` | `hardware.realsense.{enable,gui.enable,cli.enable}` | udev rules for Intel RealSense cameras, plus `librealsense` (gui or cli build). |
| `zsa` | `hardware.zsa.{wally,oryx,legacy}.enable` | udev rules for ZSA keyboards (Moonlander, Ergodox EZ, Planck EZ). |
| `hyprpolkitagent` | `services.hyprpolkitagent.enable` | systemd user service running the hypr polkit agent. |
| `tuwunel` | `services.tuwunel.enable` | systemd service for the tuwunel Matrix server (`pkgs.matrix-tuwunel`). `registration_token_file` is loaded as a systemd credential and the generated config points at it. |
| `affine` | `services.affine.enable` | Runs a self-hosted AFFiNE server (`pkgs.playground.affine-server`) natively under hardened systemd units - no container runtime. Provisions PostgreSQL (+pgvector) and Redis, loads sops-nix secrets via `LoadCredential`, serves local-FS (or best-effort S3) blob storage, and can front itself with an optional nginx+ACME reverse proxy. |
| `projectsend` | `services.projectsend.enable` | Runs ProjectSend v2 (Laravel client file-sharing) natively: php-fpm + nginx (X-Accel-Redirect download offload) + two queue workers + per-minute scheduler timer, with optional local MariaDB/Redis. Package `packages.<system>.projectsend` is the prebuilt upstream release zip, tracked by nvfetcher. Secrets loaded via systemd LoadCredential. |
| `pingvin-share` | `services.pingvin-share-x.enable` | Runs pingvin-share-x (self-hosted file sharing, built from source; see `packages.x86_64-linux` above) natively as NestJS backend + Next.js frontend systemd services, SQLite only. Optional nginx vhost splits `/api`. Config declarative (`settings` -> `config.yaml`), secrets spliced in at runtime from LoadCredential. Option namespace is `services.pingvin-share-x`, not `services.pingvin-share` (removed nixpkgs name). `package` defaults to stable; set `pingvin-share-x-beta` for the v2 beta. |

| `arduino-flasher-cli` | `programs.arduino-flasher-cli.enable` | Installs the `arduino-flasher-cli` package and a udev rule tagging the Qualcomm EDL device (`05c6:9008`, an UNO Q held in Emergency Download mode) with `uaccess`, so flashing works without root. `group` additionally grants the device to a group, for flashing over SSH or on a machine with no local seat; `extraUdevRules` covers board variants with other USB IDs. |

`default` imports every module above (from `nix/modules/nixos/default.nix`);
enable only the ones you want, since each module's config is gated behind its own
enable option.

**`affine` prerequisites & first admin.** `x86_64-linux` only; ~4 vCPU / 2 GB
RAM at runtime. Building `affine-server` needs network egress to `ghcr.io` and
~1-2 GB of scratch/disk to unpack the pinned OCI image. PostgreSQL and Redis
are provided by the module itself - no separate install unless you bring your
own. sops-nix (or agenix) is only needed for a remote/BYO database, S3
storage, or seeding the first admin account; a domain with ports 80/443 open
is only needed for the optional nginx+ACME path
(`services.affine.nginx.enable`). Minimal usage:

```nix
services.affine = {
  enable = true;
  externalUrl = "https://affine.example.com";
};
```

Seed the first admin with `services.affine.admin.email` +
`admin.passwordFile` (sops), or leave both unset and create the account at
`<externalUrl>/admin` after first boot. Post-v1 (not yet built): the
pgvector-backed AI/full-text indexer, S3 storage promoted out of best-effort,
a from-source (Path A) build behind the same package contract, a `nixosTest`
VM integration test, and ARM64.

### `homeManagerModules`

- `nvchad` - `programs.nvchad`. Installs neovim through
  `programs.neovim` and materializes the NvChad plugin set into a lazy.nvim local
  packdir at `~/.config/nvim/lazyPlugins`. Options:
  - `enable`
  - `package` - the (unwrapped) neovim to install
  - `completion` - `"nvim-cmp"` (default) or `"blink-cmp"`. `blink-cmp` pulls in
    NvChad ui's own blink.cmp spec (`nvchad.blink.lazyspec`), which disables
    nvim-cmp; it rides your starter's `import = "nvchad.plugins"`, so no plugin
    spec edits are needed
  - `lazyPlugins` - the default plugin list (the NvChad set plus the runtime
    plugins it needs, including blink.cmp and neo-tree.nvim as ready-to-use
    alternatives to nvim-cmp and nvim-tree); normally left untouched
  - `extraEarlyPlugins` - extra non-lazy plugins (loaded at startup)
  - `extraLazyPlugins` - extra plugins added to the lazy.nvim local search path
  - `extraEarlyConfig` / `extraConfig` - Lua placed early / later in the
    generated `init.lua`; put your NvChad starter's init bootstrap in
    `extraConfig` and your `lua/` modules at `~/.config/nvim/lua` via
    `xdg.configFile`.
- `cspell` - `programs.cspell`. Writes `~/.config/cspell/cspell.json`, importing
  the dictionary packs from the `cspell-dicts` input.

`default` imports both modules above (from
`nix/modules/home-manager/default.nix`).

### `devShells.x86_64-linux`

- `default` - `nvfetcher`, for regenerating the `nix/pkgs/{vimPlugins,playground}/_sources`.
- `cynthion`, `linux-show-player`, `memtimings-linux`, `ryzen-monitor-ng` -
  per-package shells (`ryzen-monitor-ng` uses `inputsFrom` for phase-by-phase
  debugging).

## Custom vim plugins and the update pipeline

The custom vim plugin sources are decoupled from their build definitions:

- nvfetcher tracks each plugin's latest upstream commit into
  `nix/pkgs/vimPlugins/_sources/generated.{json,nix}`.
- Regenerate locally:

  ```sh
  nix develop -c nvfetcher \
    -c nix/pkgs/vimPlugins/nvfetcher.toml \
    -o nix/pkgs/vimPlugins/_sources
  ```

All bump workflows gate their commit on `checks.x86_64-linux.default` (the
comprehensive CI gate, see [CI](#ci) below):

- `.github/workflows/update.yml` - daily (and on `nvfetcher.toml` changes),
  re-runs nvfetcher, builds the checks, and commits the regenerated `_sources`
  only if they pass.
- `.github/workflows/update-playground.yml` - the same, for the `playground` set
  (`nix/pkgs/playground/nvfetcher.toml`); gates its commit on the full
  `checks.x86_64-linux.default`.
- `.github/workflows/update-flake-lock.yml` - weekly, runs `nix flake update`,
  builds the checks, and commits `flake.lock` only if it passes.

The NvChad set (`nix/pkgs/nvchad`) rides the same `update.yml` bump: its sources
live in `nix/pkgs/vimPlugins/nvfetcher.toml`, each on NvChad's stable
branch (core `v2.5`, `ui`/`base46` `v3.0`, nvzone `main`). The `nvchad-deps`
check blocks a bump whose core asks for a plugin the home-manager module does not
ship; `nvim-loads` blocks one that no longer boots.

## CI

All CI runs a single gate over `checks.x86_64-linux`:

- **What it covers:** every first-class package (`packages` check), every custom
  vim plugin + the headless-nvim load test, the playground packages, and an
  *evaluation* of every NixOS and home-manager module (`nixos-*` / `hm-*` checks;
  each enables the module and evaluates the resulting system without building
  its full closure).
- **Run it locally:** `nix build .#checks.x86_64-linux.default`  
  or `nix run nixpkgs#nix-fast-build -- --flake .#checks.x86_64-linux --impure`.
- **When it runs:** on PRs and pushes to `main`/`master` (`ci.yml`), manually
  (workflow_dispatch), and inside the nightly/weekly bump workflows, which only
  commit a bump if the full check passes.

Not yet enforced (planned): warnings-as-errors and VM boot tests.

## Repository layout

```
flake.nix                      inputs and all outputs
nix/pkgs/                      package definitions (callPackage style)
  linux-show-player.nix
  cynthion/  memtimings-linux/  ryzen-monitor-ng/
  ursh/                        ursh (Go), urchin + llcat (Python via pyproject-nix)
  nvchad/                      NvChad plugin set (sources in vimPlugins/_sources) + NOTES.md
  vimPlugins/                  custom plugins: nvfetcher.toml, _sources/, default.nix
  playground/                  latest-upstream pkgs (workstyle): nvfetcher.toml, _sources/, default.nix
  arduino-flasher-cli/         arduino-flasher-cli + the pinned qdl v2.4 it embeds
nix/modules/
  nixos/                       cynthion, realsense, zsa, hyprpolkitagent, tuwunel, affine
                               (+ default.nix importing all)
  home-manager/                nvchad, cspell; default.nix imports both
nix/tests/nvim-loads.nix      headless-nvim integration smoke test
nix/tests/nvchad-deps.nix     NvChad core spec vs. module packdir dependency gate
nix/tests/nvchad-completion.nix  nvim-cmp / blink.cmp switch, booted through lazy.nvim
.github/workflows/            CI: ci.yml, update.yml, update-playground.yml, update-flake-lock.yml
.github/actions/nix-checks/   composite action: runs nix-fast-build over checks
```

## Consuming this flake

```nix
# flake.nix of a consumer
{
  inputs.flake-playground.url = "github:MichaelPachec0/flake-playground";
  # inputs.flake-playground.inputs.nixpkgs.follows = "nixpkgs";
}
```

```nix
# build a package directly
# nix build github:MichaelPachec0/flake-playground#cynthion

# NixOS: an overlay + a hardware module
{ inputs, ... }:
{
  nixpkgs.overlays = [ inputs.flake-playground.overlays.default ];  # pkgs.playground.*
  imports = [ inputs.flake-playground.nixosModules.cynthion ];
  hardware.cynthion.enable = true;
}

# home-manager: the NvChad module
{ inputs, ... }:
{
  imports = [ inputs.flake-playground.homeManagerModules.nvchad ];
  programs.nvchad.enable = true;
}
```

## Constraints and known gaps

- `x86_64-linux` only; the system is hardcoded in `flake.nix`.
- `allowUnfree = true` is set inside the flake.

## License

MIT. See `LICENSE`.
