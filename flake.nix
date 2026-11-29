{
  inputs = {
    # Branch strategy (see README.md):
    #   main/master -> nixos-unstable  (neovim 0.12+, latest pkgs)
    #   stable      -> nixos-25.11     (neovim 0.11.x)
    # old nixpkgs
    # github:NixOS/nixpkgs/0b73e36b1962620a8ac551a37229dd8662dac5c8?narHash=sha256-wjWLzdM7PIq4ZAe7k3vyjtgVJn6b0UeodtRFlM/6W5U%3D
    nixpkgs.url = "nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
    pyproject-nix = {
      url = "github:nix-community/pyproject.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Dictionary packs for the cspell home-manager module (plain source tree).
    cspell-dicts = {
      url = "github:streetsidesoftware/cspell-dicts";
      flake = false;
    };
    # Eval-only: lets CI evaluate the home-manager modules (hm-nvchad, hm-cspell)
    # via home-manager.lib.homeManagerConfiguration. follows nixpkgs to avoid a
    # second nixpkgs in the closure.
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # this is used to test the 4.7.0 -> 4.8.0 migration, unstable pushed zipline to 4.8.0 recently
    nixpkgs-zipline-seed.url = "github:NixOS/nixpkgs/a7868a727837f3c09cee2ce0ca671c76b1589fed";
  };
  outputs = {
    self,
    nixpkgs,
    nixpkgs-zipline-seed,
    pyproject-nix,
    ...
  } @ inputs: let
    inherit (self) outputs;
    # NOTE: for now this has only been tested with x86_64-linux.
    # TODO: adapt this a better flake style, there better written flakes out there.
    # For now though this works.
    system = "x86_64-linux";
    prepNixpkgs = _nixpkgs: system:
      import _nixpkgs {
        config.allowUnfree = true;
        inherit system;
      };
    pkgs = prepNixpkgs nixpkgs system;
    seedNixpkgs = prepNixpkgs nixpkgs-zipline-seed system;
    # The locally-defined packages, as a function of the pkgs they build against.
    # The overlay MUST build them from its own `final`, not from the `pkgs` bound
    # above: that one is pinned to x86_64-linux, so an aarch64 host consuming
    # `overlays.playground` used to get x86_64 derivations back for every
    # attribute under `pkgs.playground`. Sharing one definition here keeps the
    # flake outputs and the overlay from drifting apart.
    #
    # windscribe is deliberately absent: it needs its own overlaid nixpkgs (see
    # below) and is not part of `pkgs.playground`. The nvfetcher-tracked sets are
    # absent too -- nix/pkgs/{playground,vimPlugins} are already
    # pkgs-parameterised imports and the overlay calls them directly.
    mkLocalPkgs = pkgs': {
      # Plain nixpkgs cynthion on purpose: any override changes its hash, and
      # then cache.nixos.org has no copy and CI rebuilds the FPGA gateware
      # (about 23 minutes on a GitHub runner).
      inherit (pkgs') cynthion;
      linux-show-player = pkgs'.callPackage ./nix/pkgs/linux-show-player.nix {};
      memtimings-linux = pkgs'.callPackage ./nix/pkgs/memtimings-linux {};
      ryzen-monitor-ng = pkgs'.callPackage ./nix/pkgs/ryzen-monitor-ng {};
      nvchadPlugins = pkgs'.callPackage ./nix/pkgs/nvchad {};
      projectsend = import ./nix/pkgs/projectsend {pkgs = pkgs';};
      zipline-latest = import ./nix/pkgs/zipline {pkgs = pkgs';};
    };
    inherit
      (mkLocalPkgs pkgs)
      linux-show-player
      cynthion
      memtimings-linux
      ryzen-monitor-ng
      nvchadPlugins
      projectsend
      zipline-latest
      ;
    # Windscribe carries its own overlay (ECH-patched openssl/curl, static spdlog with
    # external fmt, c-ares), so build it against a pkgs with that overlay applied. The
    # package is self-contained: it fetches the Windscribe Desktop source (tracked by
    # nvfetcher) and its Go/prebuilt deps itself. `devMode = false` is the hardened
    # production build the NixOS module consumes.
    windscribePkgs = import nixpkgs {
      inherit system;
      config.allowUnfree = true;
      overlays = [(import ./nix/pkgs/windscribe/overlay.nix)];
    };
    windscribe = import ./nix/pkgs/windscribe {
      pkgs = windscribePkgs;
      devMode = false;
    };
    # kitty + local patches (nix/pkgs/kitty). The overlay only reads `prev`, so
    # it is applied by hand to the pkgs already in scope: importing nixpkgs a
    # second time just for it would cost eval memory. Heavy from-source build,
    # so like windscribe it stays out of mainPackages and the CI gate;
    # update-kitty.yml builds it for both architectures.
    kittyOverlay = import ./nix/pkgs/kitty/overlay.nix;
    kittyFor = pkgs': (kittyOverlay pkgs' pkgs').kitty;
    # Tooling for the self-hosted binary cache on selene (nix/pkgs/nix-cache).
    # In mainPackages so the gate builds it, which runs its test suite.
    nixCache = pkgs.callPackage ./nix/pkgs/nix-cache {};
    nixCacheAarch64 = pkgsAarch64.callPackage ./nix/pkgs/nix-cache {};
    # custom neovim plugins (nvfetcher-tracked) + the headless-nvim load test.
    customVimPlugins = import ./nix/pkgs/vimPlugins {inherit pkgs;};
    nvimLoads = import ./nix/tests/nvim-loads.nix {inherit pkgs;};
    # Fails when the tracked NvChad specs ask for a plugin the hm module lacks.
    nvchadDeps = import ./nix/tests/nvchad-deps.nix {
      inherit pkgs;
      inherit (inputs) home-manager;
      inherit (self) homeManagerModules;
    };
    # Boots lazy.nvim on the module's packdir with each programs.nvchad.completion
    # value and asserts nvim-cmp / blink.cmp is the one resolved and loadable.
    nvchadCompletion = import ./nix/tests/nvchad-completion.nix {
      inherit pkgs;
      inherit (inputs) home-manager;
      inherit (self) homeManagerModules;
    };
    # third-party packages tracked at latest upstream via nvfetcher
    # (nix/pkgs/playground) -- exposed under the `playground` attrset.
    playgroundPkgs = import ./nix/pkgs/playground {inherit pkgs;};
    # picr server + picr-ping sidecar, built from source (nix/pkgs/picr).
    picrPkgs = import ./nix/pkgs/picr {inherit pkgs;};
    # arduino-flasher-cli + the qdl revision it embeds, both built from source
    # at pinned upstream tags (nix/pkgs/arduino-flasher-cli).
    arduinoFlasherPkgs = import ./nix/pkgs/arduino-flasher-cli {inherit pkgs;};
    # affine-server pulls+patches a ~1GB OCI image; like windscribe it's kept OUT
    # of the always-built CI aggregates (playground/default checks) but stays
    # buildable on demand and available to the NixOS module. Bumps are still
    # tracked by nvfetcher; the module is eval-checked cheaply (nixos-affine).
    # pingvin-share-x/-beta excluded too: heavy from-source npm builds
    # (NestJS backend, Next.js frontend, Prisma engine FOD, from-source
    # sharp rebuild). Buildable on demand
    # (nix build .#pingvin-share-x{,-beta}); covered by the cheap
    # nixos-pingvin-share eval check + on-demand pingvin-share-vm test.
    playgroundCiPkgs = removeAttrs playgroundPkgs ["affine-server" "pingvin-share-x" "pingvin-share-x-beta"];
    # aarch64 support for affine-server (e.g. an ARM server). Build the playground
    # set against an aarch64 pkgs so the NixOS module's default package
    # (self.packages.${system}.affine-server) resolves on aarch64-linux hosts.
    # playground/default.nix picks the arm64 nvfetcher source automatically.
    # Only affine-server is exposed for aarch64 (see packages.aarch64-linux below);
    # the rest of the flake stays x86_64-only. Building it needs an aarch64 builder.
    pkgsAarch64 = prepNixpkgs nixpkgs "aarch64-linux";
    playgroundPkgsAarch64 = import ./nix/pkgs/playground {pkgs = pkgsAarch64;};
    picrPkgsAarch64 = import ./nix/pkgs/picr {pkgs = pkgsAarch64;};
    projectsendAarch64 = import ./nix/pkgs/projectsend {pkgs = pkgsAarch64;};
    ziplineLatestAarch64 = import ./nix/pkgs/zipline {pkgs = pkgsAarch64;};
    # The first-class package set. Factored into a let-binding so both
    # `packages.x86_64-linux` and the `packages` check can consume it (DRY).
    mainPackages = {
      nix-cache = nixCache;
      inherit
        linux-show-player
        cynthion
        memtimings-linux
        ryzen-monitor-ng
        ;
      inherit (arduinoFlasherPkgs) arduino-flasher-cli qdl-arduino;
      inherit (nvchadPlugins) nvchad nvchad-ui base46 minty volt menu;
    };
    # Per-module eval checks (enable + evaluate each module). See
    # nix/tests/eval-modules.nix. Attr names: nixos-* and hm-*.
    moduleChecks = import ./nix/tests/eval-modules.nix {
      inherit (nixpkgs) lib;
      inherit pkgs system;
      inherit (inputs) home-manager;
      inherit (self) nixosModules;
      inherit (self) homeManagerModules;
    };
    # Heavy on-demand VM integration test for picr: boots a real VM running
    # services.picr with managed Postgres and asserts the server comes up,
    # migrations ran, and the frontend is served. Needs KVM; NOT in the merge
    # gate (kept out of the `default` aggregate below). Run on demand with
    #   nix build .#checks.x86_64-linux.picr-vm -L
    picrVmTest = import ./nix/tests/picr-vm.nix {
      inherit pkgs;
      inherit (self) nixosModules;
    };
    # Heavy on-demand VM test for pingvin-share-x: boots
    # services.pingvin-share-x, checks migrate/backend/frontend units,
    # backend health, frontend serves, config.yaml composed. Needs KVM;
    # NOT in the merge gate.
    #   nix build .#checks.x86_64-linux.pingvin-share-vm -L
    pingvinShareVmTest = import ./nix/tests/pingvin-share.nix {inherit pkgs self;};
    # zipline-latest VM test: the official nixpkgs services.zipline running the
    # zipline-latest package, fresh installs only. Node `pg` (PostgreSQL, with
    # the zipline-extras pre-check as a no-op) and node `pglite` (plain
    # settings, embedded PGlite).
    #   nix build .#checks.x86_64-linux.zipline-latest-vm -L
    ziplineLatestVmTest = import ./nix/tests/zipline-latest-vm.nix {inherit pkgs self;};
    # zipline-latest migration VM test, seeded from a real nixpkgs 4.7.0
    # install (pinned nixpkgs-zipline-seed input). Node `gate`: a corrupted
    # 4.7.0 history is refused by upstream, with a zipline-extras warning and
    # backup. Node `migration`: in-place 4.7.0 -> zipline-latest adoption, then
    # the PGlite cutover.
    #   nix build .#checks.x86_64-linux.zipline-latest-migration-vm -L
    ziplineLatestMigrationVmTest = import ./nix/tests/zipline-latest-migration-vm.nix {inherit pkgs self seedNixpkgs;};
    # VM test for the self-hosted binary cache (services.nix-cache-host):
    # selene + ci + consumer nodes, upload/import/serve/prune end to end.
    #   nix build .#checks.x86_64-linux.nix-cache-vm -L
    nixCacheVmTest = import ./nix/tests/nix-cache-vm.nix {inherit pkgs self;};
    # The heavy VM tests above, by check name. They stay in checks.x86_64-linux
    # (so `nix build .#checks.x86_64-linux.<name>` and `nix flake check` still
    # reach them), but the CI split below keeps them out of the merge gate.
    vmChecks = {
      picr-vm = picrVmTest;
      pingvin-share-vm = pingvinShareVmTest;
      zipline-latest-vm = ziplineLatestVmTest;
      zipline-latest-migration-vm = ziplineLatestMigrationVmTest;
      nix-cache-vm = nixCacheVmTest;
    };
    # What each CI job pushes to the self-hosted cache: every output (dev,
    # man, ... included) of the derivations that job builds. A list of paths,
    # not a linkFarm built just for pinning: building a farm would force CI to
    # download every already-cached input just to link it. See .github/actions/nix-cache-bundle.
    outPathsOf = drvs: nixpkgs.lib.concatMap (d: map (o: d.${o}.outPath) (d.outputs or ["out"])) drvs;
    # `default` is left out too: it is a linkFarm of every other gate entry, so
    # in CI it only made nix-eval-jobs evaluate the whole surface a second time,
    # as ONE attr in ONE worker. That worker peaked at 12.5-13.5 GB on the 16 GB
    # runner (over --eval-max-memory-size, deep into swap) while the other
    # worker sat idle. Dropping it cuts the peak worker by 25-45% and eval
    # time by ~45%, with identical build coverage. The gate keeps growing
    # with every module check; the lasting fix is sharding it across jobs.
    ciGate = removeAttrs self.checks.x86_64-linux (builtins.attrNames vmChecks ++ ["default"]);
    # Everything packages.aarch64-linux offers that actually builds there; CI
    # builds it on ubuntu-24.04-arm so aarch64 hosts (selene) substitute it.
    # kitty is left out: a heavy build with its own workflow (update-kitty.yml).
    aarch64CiPackages = nixpkgs.lib.filterAttrs (_: d: nixpkgs.lib.meta.availableOn pkgsAarch64.stdenv.hostPlatform d) (removeAttrs self.packages.aarch64-linux ["kitty"]);
  in {
    # windscribe is exposed for on-demand `nix build .#windscribe` but kept OUT of
    # mainPackages so the heavy C++ build doesn't run in the packages/default CI aggregates.
    # The NixOS module is still eval-checked (nixos-windscribe) via the cheap .drvPath trick.
    packages.x86_64-linux =
      mainPackages
      // {
        inherit windscribe;
        # kitty with the local patches; heavy, built by update-kitty.yml only.
        kitty = kittyFor pkgs;
        inherit projectsend;
        # zipline-latest: heavy pnpm build; kept out of mainPackages (and so out
        # of the CI gate). Built by update-zipline.yml and by the two zipline
        # VM tests (official services.zipline + this package) in ci.vm.
        inherit zipline-latest;
        inherit
          (playgroundPkgs)
          affine-server
          affine-mcp-server
          freebuff
          pingvin-share-x
          pingvin-share-x-beta
          ;
        inherit (picrPkgs) picr picr-ping;
      };

    # aarch64-linux: affine-server, so `services.affine` (default package =
    # self.packages.${system}.affine-server) works on an aarch64-linux host, plus
    # freebuff, whose nvfetcher sources cover aarch64 (see
    # nix/pkgs/playground/nvfetcher.toml). Both need an aarch64 builder; the rest
    # of the flake stays x86_64-only.
    # picr and picr-ping are also exposed for aarch64-linux so the NixOS module's
    # default package (self.packages.${system}.picr) resolves on aarch64-linux
    # hosts; like affine-server above, this needs an aarch64 builder to actually
    # build.
    packages.aarch64-linux = {
      nix-cache = nixCacheAarch64;
      # Not in ci.packages (see aarch64CiPackages); update-kitty.yml builds it.
      kitty = kittyFor pkgsAarch64;
      inherit
        (playgroundPkgsAarch64)
        affine-server
        freebuff
        pingvin-share-x
        pingvin-share-x-beta
        ;
      inherit (picrPkgsAarch64) picr picr-ping;
      projectsend = projectsendAarch64;
      zipline-latest = ziplineLatestAarch64;
    };

    # Nested trees; build one with e.g.
    #   nix build .#legacyPackages.x86_64-linux.vimPlugins.wtf-nvim
    #   nix build .#legacyPackages.x86_64-linux.playground.workstyle
    legacyPackages.x86_64-linux = {
      vimPlugins = customVimPlugins;
      playground = playgroundPkgs;
      picr = picrPkgs;
      arduino-flasher-cli = arduinoFlasherPkgs;
      # What CI builds, split so the jobs run in parallel (.github/workflows/ci.yml,
      # via the nix-checks action's flake-attr input):
      #   ci.gate - every check except the VM tests: the merge gate, and what the
      #             daily bump workflows gate their commits on.
      #   ci.vm   - the VM tests, built by a separate CI job with its own timeout.
      #   cacheRoots.<set> - output paths the cache push of that job uploads.
      #   ci.kitty - the patched kitty alone, for update-kitty.yml.
      # nix-fast-build over all of checks.x86_64-linux used to build the VM tests
      # inside the gate, which pushed CI past its 30-minute timeout.
      ci = {
        gate = ciGate;
        vm = vmChecks;
        kitty.kitty = kittyFor pkgs;
        # Per CI set, the outputs nix-cache-bundle pushes (set name = cache
        # namespace). Bump sets add what their workflow builds beyond the gate.
        cacheRoots = let
          gate = builtins.attrValues ciGate;
        in {
          gate = outPathsOf gate;
          bump-vimplugins = outPathsOf gate;
          bump-playground = outPathsOf gate;
          bump-projectsend = outPathsOf gate;
          bump-flake-lock = outPathsOf gate;
          bump-picr = outPathsOf (gate ++ [picrPkgs.picr picrPkgs.picr-ping]);
          bump-pingvin = outPathsOf (gate ++ [playgroundPkgs.pingvin-share-x playgroundPkgs.pingvin-share-x-beta vmChecks.pingvin-share-vm]);
          bump-windscribe = outPathsOf (gate ++ [windscribe]);
          bump-zipline = outPathsOf (gate ++ [zipline-latest vmChecks.zipline-latest-vm vmChecks.zipline-latest-migration-vm]);
        };
      };
    };

    legacyPackages.aarch64-linux.ci = {
      packages = aarch64CiPackages;
      kitty.kitty = kittyFor pkgsAarch64;
      cacheRoots.gate = outPathsOf (builtins.attrValues aarch64CiPackages);
    };

    # CI gate (see .github/workflows). `vimplugins` builds every custom plugin
    # (each runs its own nvim-require-check); `nvim-loads` boots headless nvim
    # with the whole set. The daily nvfetcher bump only commits if these pass.
    checks.x86_64-linux =
      {
        nvim-loads = nvimLoads;
        nvchad-deps = nvchadDeps;
        nvchad-completion = nvchadCompletion;
        vimplugins = pkgs.linkFarmFromDrvs "vimplugins" (builtins.attrValues customVimPlugins);
        playground = pkgs.linkFarmFromDrvs "playground" (builtins.attrValues playgroundCiPkgs);
        # Build every first-class package. This is the coverage that was missing:
        # nothing under packages.x86_64-linux was built in CI before.
        #
        # CI_SKIP_PACKAGES (space separated attr names) drops packages from this
        # check. The nix-checks action sets it for guarded packages that no
        # binary cache holds, so CI warns instead of building them from source.
        # It is read only under --impure; a pure eval always builds everything.
        packages = pkgs.linkFarmFromDrvs "packages" (builtins.attrValues (
          removeAttrs mainPackages (nixpkgs.lib.splitString " " (builtins.getEnv "CI_SKIP_PACKAGES"))
        ));
        # Heavy VM integration test; on-demand only, deliberately absent from the
        # `default` aggregate and the CI gate.
        picr-vm = picrVmTest;
        pingvin-share-vm = pingvinShareVmTest;
        zipline-latest-vm = ziplineLatestVmTest;
        zipline-latest-migration-vm = ziplineLatestMigrationVmTest;
        nix-cache-vm = nixCacheVmTest;
        # Aggregate of EVERYTHING, so `nix build .#checks.x86_64-linux.default`
        # exercises the full surface locally even without nix-fast-build.
        default = pkgs.linkFarmFromDrvs "checks-default" (
          (builtins.attrValues customVimPlugins)
          ++ (builtins.attrValues playgroundCiPkgs)
          ++ (builtins.attrValues mainPackages)
          ++ (builtins.attrValues moduleChecks)
          ++ [nvimLoads nvchadDeps nvchadCompletion]
        );
      }
      // moduleChecks;
    overlays = let
      # Everything here is built from `final`, so `pkgs.playground.<name>` follows
      # the host that applied the overlay (aarch64-linux, aarch64-darwin, ...)
      # instead of the x86_64-linux `pkgs` this flake evaluates its own outputs
      # against. Per-package `meta.platforms` still decides what actually builds.
      playground = final: prev: let
        local = mkLocalPkgs final;
      in {
        playground =
          {
            inherit
              (local)
              linux-show-player
              cynthion
              ryzen-monitor-ng
              # ursh urchin
              llcat
              ;
            # nvchad set: pkgs.playground.nvchad.{nvchad,nvchad-ui,base46,minty,volt,menu,all}
            nvchad = local.nvchadPlugins;
          }
          # nvfetcher-tracked latest-upstream packages: pkgs.playground.workstyle, ...
          // import ./nix/pkgs/playground {pkgs = final;};
      };
      # Inject the migrated custom vim plugins into pkgs.vimPlugins. Drop-in for
      # nix-config's old `local` overlay, so `pkgs.vimPlugins.<name>` keeps
      # resolving for consumers.
      vimPlugins = final: prev: {
        vimPlugins = prev.vimPlugins // (import ./nix/pkgs/vimPlugins {pkgs = prev;});
      };
      # Built from `final` so aarch64-linux (and any other host that applies
      # this overlay) resolves its own picr/picr-ping instead of the
      # x86_64-linux `pkgs` this flake evaluates its own outputs against.
      picr = final: prev: let
        s = import ./nix/pkgs/picr {pkgs = final;};
      in {
        # DEFERRED (spec section 8): top-level pkgs.picr vs pkgs.playground.picr.
        inherit (s) picr picr-ping;
      };
      # Replaces pkgs.zipline with the latest upstream stable release. Meant
      # for a separate package set (e.g. a `latest` overlay giving
      # pkgs.latest.zipline), so the main set keeps the nixpkgs zipline.
      # Built from `final` so non-x86_64 hosts get their own build.
      zipline-latest = final: prev: {
        zipline = import ./nix/pkgs/zipline {pkgs = final;};
      };
      # kitty with the local patches (partial damage reporting, launch from a
      # removed working directory). Replaces pkgs.kitty. Opt-in, not part of
      # `default`: it rebuilds kitty and needs an unstable nixpkgs.
      kitty = kittyOverlay;
    in {
      inherit playground vimPlugins picr zipline-latest kitty;
      default = playground;
    };
    nixosModules = let
      cynthion = import ./nix/modules/nixos/cynthion inputs;
      realsense = import ./nix/modules/nixos/realsense inputs;
      zsa = import ./nix/modules/nixos/zsa inputs;
      hyprpolkitagent = import ./nix/modules/nixos/hyprpolkitagent;
      tuwunel = import ./nix/modules/nixos/tuwunel inputs;
      windscribe = import ./nix/modules/nixos/windscribe inputs;
      affine = import ./nix/modules/nixos/affine inputs;
      mcp = import ./nix/modules/nixos/mcp inputs;
      picr = import ./nix/modules/nixos/picr inputs;
      projectsend = import ./nix/modules/nixos/projectsend inputs;
      pingvin-share = import ./nix/modules/nixos/pingvin-share inputs;
      arduino-flasher-cli = import ./nix/modules/nixos/arduino-flasher-cli inputs;
      zipline-extras = import ./nix/modules/nixos/zipline-extras inputs;
      nix-cache-host = import ./nix/modules/nixos/nix-cache-host inputs;
    in {
      inherit cynthion realsense zsa hyprpolkitagent tuwunel windscribe affine mcp projectsend picr pingvin-share arduino-flasher-cli zipline-extras nix-cache-host;

      # default imports every NixOS module under nix/modules/nixos.
      default = import ./nix/modules/nixos inputs;
    };
    homeManagerModules = let
      nvchad = import ./nix/modules/home-manager/nvchad;
      cspell = import ./nix/modules/home-manager/cspell inputs;
    in {
      inherit nvchad cspell;
      # default imports every home-manager module under nix/modules/home-manager.
      default = import ./nix/modules/home-manager inputs;
    };
    devShells.x86_64-linux = {
      # `nix develop` -> nvfetcher for regenerating nix/pkgs/vimPlugins/_sources.
      default = pkgs.mkShell {packages = [pkgs.nvfetcher pkgs.python3];};
      cynthion =
        pkgs.mkShell {packages = [cynthion];};
      linux-show-player =
        pkgs.mkShell {packages = [linux-show-player];};
      memtimings-linux = pkgs.mkShell {packages = [memtimings-linux];};
      ryzen-monitor-ng = pkgs.mkShell {
        inputsFrom = [ryzen-monitor-ng];
        shellHook = ''
          echo "Ready to debug phases"
          echo "Run: configurePhase, buildPhase, installPhase, etc."
        '';
      };
      # windscribe = let
      #   cli = with pkgs; [dpkg openvpn stunnel];
      #   desktop = with pkgs; [];
      # in {
      #   default = pkgs.mkShell {packages = cli ++ desktop;};
      #   cli = pkgs.mkShell {packages = cli;};
      #   desktop = pkgs.mkShell {packages = desktop;};
      # };
    };
  };
}
