{
  description = "swift-vips - Swift bindings for libvips";

  # Pins live in .tack/pins.toml (`recomposable = true`); flake.nix only declares
  # placeholders so plain flakes can `follows` them (manic-systems/tack#260).
  inputs = {
    empty = {
      url = "file+https://raw.githubusercontent.com/NixOS/nixpkgs/619c39f6eac5d1ed6b8f073a9414baf7034b2356/nixos/tests/empty-file";
      flake = false;
    };
    nixpkgs.follows = "empty";
  };

  outputs =
    { self, ... }@args:
    let
      inputs = (import ./.tack) {
        overrides = args.tackOverrides or { };
        flakeInputs = args;
      };
      inherit (inputs) nixpkgs;
      inherit (nixpkgs) lib;

      eachSystem =
        f:
        lib.genAttrs [ "x86_64-linux" "aarch64-linux" "aarch64-darwin" ] (
          system: f nixpkgs.legacyPackages.${system}
        );

      only =
        paths:
        lib.fileset.toSource {
          root = ./.;
          fileset = lib.fileset.unions paths;
        };

      swiftVipsFor =
        pkgs:
        pkgs.swiftPackages.stdenv.mkDerivation (finalAttrs: {
          pname = "swift-vips";
          version = "0";
          # SwiftPM rejects a manifest whose test target has no sources, so the
          # tests come too, without their images.
          src = only [
            ./Package.swift
            ./Package.resolved
            ./Plugins
            ./Sources
            (lib.fileset.fileFilter (f: f.hasExt "swift") ./Tests)
          ];

          swiftpmDeps = pkgs.swiftPackages.fetchSwiftPMDeps {
            src = only [ ./Package.resolved ];
            # Carries the digest: under a fixed name a changed pin reuses the old
            # store path instead of failing on the hash.
            name = "swift-vips-deps-${builtins.substring 0 12 (builtins.hashFile "sha256" ./Package.resolved)}";
            hash = "sha256-UfdJWy5mmh6vHJrBJ261DbWcudQwf2ZV+whDDCTXOcE=";
          };

          nativeBuildInputs = with pkgs; [
            swift
            swiftpm
            pkg-config
          ];
          # Propagated: the modules import vips.h, the archives call into it.
          propagatedBuildInputs =
            with pkgs;
            [
              vips.dev

              # Everything vips.pc and glib.pc name under Requires.private.
              # pkg-config walks those only for --static; SwiftPM's own parser
              # walks them always, and drops all cflags when one is missing. On
              # "'glib.h' file not found", look for a "couldn't find pc file"
              # warning before it and add that package here.
              cfitsio
              cgif
              dav1d.dev
              expat.dev
              fftw.dev
              fribidi
              glib.dev
              hdf5.dev
              lcms2.dev
              libarchive.dev
              libdatrie.dev
              libexif
              libgsf.dev
              libhwy
              libimagequant
              libraw.dev
              librsvg.dev
              libspng.dev
              libthai
              libultrahdr.dev
              libwebp
              libxdmcp.dev
              matio
              openexr.dev
              openjpeg.dev
              openssl.dev
              orc.dev
              pango.dev
              pcre2.dev

              # glib.pc asks for sysprof-capture-4, which nixpkgs has on Linux
              # only. Nothing links it, so an empty .pc suffices.
              (writeTextFile {
                name = "sysprof-capture-4-stub";
                destination = "/lib/pkgconfig/sysprof-capture-4.pc";
                text = ''
                  Name: sysprof-capture-4
                  Description: stub for SwiftPM's Requires.private resolution
                  Version: 3.38.0
                  Cflags:
                  Libs:
                '';
              })
            ]
            ++ lib.optionals stdenv.hostPlatform.isLinux [
              libselinux.dev
              libsepol.dev
              util-linux.dev
            ];

          # Not swift-build, the default since 6.4: it is unreliable in nixpkgs.
          swiftpmFlags = [
            "--build-system"
            "native"
          ];

          # swiftpmHook installs shared libraries only, and SwiftPM archives a
          # library only when told to.
          postPatch = ''
            sed -i 's/\.library(name: "[A-Za-z]*",/& type: .static,/' Package.swift
          '';
          # Importing VIPS loads the modules it imports, so they ship too.
          postInstall =
            let
              os = if pkgs.stdenv.hostPlatform.isDarwin then "macosx" else "linux";
            in
            ''
              products=$(swiftpmBinPath)
              install -Dm644 -t $out/lib "$products"/libVIPS{,Introspection}.a
              install -Dm644 -t $out/lib/swift/${os} \
                "$products"/Modules/{VIPS,VIPSIntrospection,Logging}.swift{module,doc}

              mkdir -p $out/include
              cp -r Sources/Cvips $out/include/
              cp -r Sources/CvipsShim/include $out/include/CvipsShim
              echo 'module CvipsShim { header "CvipsShim.h" export * }' > $out/include/CvipsShim/module.modulemap
            '';

          passthru.tests = {
            unit = finalAttrs.finalPackage.overrideAttrs {
              pname = "swift-vips-unit-tests";
              src = only [
                ./Package.swift
                ./Package.resolved
                ./Plugins
                ./Sources
                ./Tests
              ];
              doCheck = true;
              # A test bundle can exit 0 having run nothing.
              preCheck = ''
                swiftpmFlagsArray+=(--xunit-output "$TMPDIR/results.xml")
              '';
              postCheck = ''
                grep -qs '<testcase classname="VIPSTests\.' "$TMPDIR"/results*.xml
              '';
              # A directory: fixupPhase records the propagated inputs in it.
              installPhase = "mkdir $out";
            };

            # What the package installs is enough to import, link and run.
            consumer = pkgs.swiftPackages.stdenv.mkDerivation {
              name = "swift-vips-consumer";
              src = ./nix/consumer;
              inherit (finalAttrs) nativeBuildInputs swiftpmFlags;
              buildInputs = [ finalAttrs.finalPackage ];
              preBuild = ''
                for flag in $(pkg-config --cflags vips); do swiftpmFlagsArray+=(-Xcc "$flag"); done
                for flag in $(pkg-config --libs vips); do swiftpmFlagsArray+=(-Xlinker "$flag"); done
              '';
              installPhase = ''
                "$(swiftpmBinPath)/consumer"
                touch $out
              '';
            };
          };

          meta = {
            description = "Swift bindings for libvips";
            homepage = "https://github.com/kradalby/swift-vips";
            license = lib.licenses.mit;
          };
        });
    in
    {
      packages = eachSystem (pkgs: {
        default = swiftVipsFor pkgs;
      });

      checks = eachSystem (pkgs: {
        inherit (self.packages.${pkgs.stdenv.hostPlatform.system}.default.tests) unit consumer;
      });

      # `nix develop`: the package's own stdenv and inputs.
      devShells = eachSystem (pkgs: {
        default = (pkgs.mkShell.override { inherit (pkgs.swiftPackages) stdenv; }) {
          inputsFrom = [ self.packages.${pkgs.stdenv.hostPlatform.system}.default ];
          # No cache has swift-format for Darwin, and building it needs Xcode.
          packages = lib.optional pkgs.stdenv.hostPlatform.isLinux pkgs.swiftPackages.swift-format;
        };
      });
    };
}
