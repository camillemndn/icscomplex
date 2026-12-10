let
  inputs = import ./lon.nix;
  system = "x86_64-linux";

  pkgs = import inputs.nixpkgs {
    inherit system;
    overlays = [
      (_: prev: {
        quarto =
          (prev.quarto.override {
            pandoc = prev.stdenvNoCC.mkDerivation (finalAttrs: {
              pname = "pandoc-cli";
              version = "3.10";
              src = prev.fetchurl {
                url = "https://github.com/jgm/pandoc/releases/download/${finalAttrs.version}/pandoc-${finalAttrs.version}-linux-amd64.tar.gz";
                hash = "sha256-4PivYtDyZ9IrqlvO/m1d2joJfMxg3nlLdZ/gMVmSMkQ=";
              };
              nativeBuildInputs = [ pkgs.autoPatchelfHook ];
              buildInputs = with prev; [
                stdenv.cc.cc.lib
                zlib
              ];
              installPhase = ''
                install -Dm755 bin/pandoc $out/bin/pandoc
                ln -s pandoc $out/bin/pandoc-cli
              '';
              meta.mainProgram = "pandoc";
            });
          }).overrideAttrs
            (
              finalAttrs: old: {
                version = "1.10.18";
                src = prev.fetchurl {
                  url = "https://github.com/quarto-dev/quarto-cli/releases/download/v${finalAttrs.version}/quarto-${finalAttrs.version}-linux-amd64.tar.gz";
                  hash = "sha256-r60HG1vSLALy0wBpV0MYnTZQ4FN6Uwc+ZUtjDP8rDHM=";
                };
                patches = (old.patches or [ ]) ++ [
                  ./mermaid-pdf.patch
                  # The ipynb renderer nests a Blocks preamble of layout-ncol figures, which
                  # pandoc 3.10 rejects in pandoc.Div (manuscript notebook output).
                  ./quarto-ipynb-layout.patch
                ];
              }
            );
      })
    ];
  };

  inherit (pkgs) lib;
  inherit (lib) fileset;

  # R packages for rendering come from renv.lock; quarto finds them through
  # renderEnv.variables.
  renderEnv = (import inputs.quarto2nix { inherit pkgs; }).mkEnv { src = ./.; };

  # Editor and terminal tools on top of the R packages of the render.
  devR = renderEnv.R.override (old: {
    packages =
      old.packages
      ++ (with pkgs.rPackages; [
        devtools
        languageserver
        quarto
      ]);
  });

  renderInputs = [
    pkgs.librsvg
    pkgs.quarto
    pkgs.texliveFull
    pkgs.which
  ];

  renderVariables = renderEnv.variables // {
    LOCALE_ARCHIVE = "${pkgs.glibcLocales}/lib/locale/locale-archive";
    LC_ALL = "en_US.UTF-8";
  };

  tracked = fileset.gitTracked ./.;

  # A deck is a directory of `slides` whose `index.qmd` is tracked; nested
  # `index.qmd` (an abstract) are not decks of their own.
  slideNames = map (p: baseNameOf (dirOf p)) (
    builtins.filter (p: baseNameOf p == "index.qmd" && dirOf (dirOf p) == ./slides) (
      fileset.toList (fileset.intersection tracked ./slides)
    )
  );

  # Each deck renders the formats its front matter lists.
  buildSlides =
    name:
    pkgs.stdenv.mkDerivation (
      renderVariables
      // {
        name = "camillemondon-icscomplex-slides-${name}";
        src = fileset.toSource {
          root = ./.;
          fileset = fileset.intersection tracked (
            fileset.unions [
              ./data
              ./images
              ./references
              ./slides/_extensions
              ./slides/authors.yml
              (./slides + "/${name}")
            ]
          );
        };
        nativeBuildInputs = renderInputs;
        buildPhase = ''
          export HOME=$TMPDIR TEXMFVAR=$TMPDIR/texmf-var
          quarto render slides/${name}/index.qmd
        '';
        installPhase = ''
          mkdir -p $out
          # Keep execution caches and sources out of the published deck.
          tar -C slides/${name} --exclude=./index_cache --exclude=./.quarto --exclude=./_extensions \
            -cf - . | tar -C "$out" -xf -
          rm -f $out/*.qmd $out/data $out/references
          # The deck links to images outside it: the published deck carries them.
          rm $out/images
          cp -rL --no-preserve=mode slides/${name}/images $out/images
        '';
      }
    );

  slides = lib.genAttrs slideNames buildSlides;

  pre-commit-hook = (import inputs.git-hooks).run {
    src = ./.;

    # Use the same Panache derivation in the hooks and the development shell.
    tools = { inherit (pkgs) panache; };

    hooks = {
      statix = {
        enable = true;
        # lon rewrites this generated file on every update.
        args = [
          "--ignore"
          "lon.nix"
        ];
      };
      deadnix.enable = true;
      rfc101 = {
        enable = true;
        name = "RFC-101 formatting";
        entry = "${lib.getExe pkgs.nixfmt}";
        files = "\\.nix$";
      };
      commitizen.enable = true;
      # Plain Markdown notes and READMEs are left as written.
      panache-format = {
        enable = true;
        files = "\\.(qmd|Rmd)$";
      };
      panache-lint = {
        enable = true;
        files = "\\.(qmd|Rmd)$";
      };
    };
  };
in

rec {
  devShells.default = pkgs.mkShell (
    renderEnv.variables
    // {
      PANACHE_BIN = lib.getExe pkgs.panache;
      nativeBuildInputs = with pkgs; [
        lon
        quarto
        devR
        texliveFull
        librsvg
        panache
        air-formatter
        ruff
      ];
      shellHook = ''
        ${pre-commit-hook.shellHook}
      '';
    }
  );

  packages.x86_64-linux = {
    website = pkgs.stdenv.mkDerivation (
      renderVariables
      // {
        name = "camillemondon-icscomplex";
        src = builtins.fetchGit ./.;

        nativeBuildInputs = renderInputs ++ [ pkgs.image_optim ];

        HOME = ".";

        buildPhase = ''
          quarto render index.qmd
          image_optim --recursive _manuscript
        '';

        installPhase = ''
          cp -r _manuscript $out
          mkdir -p $out/slides
          ${lib.concatMapStrings (n: ''
            cp -r --no-preserve=mode ${slides.${n}} $out/slides/${n}
          '') slideNames}
        '';
      }
    );
  }
  // lib.mapAttrs' (n: lib.nameValuePair "slides-${n}") slides;

  checks.default = {
    inherit packages;
  };
}
