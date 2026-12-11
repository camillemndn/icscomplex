let
  inputs = import ./lon.nix;
  system = "x86_64-linux";
  pkgs = import inputs.nixpkgs { inherit system; };
  inherit (pkgs) lib;
  quarto2nix = import inputs.quarto2nix { inherit pkgs; };

  quarto = quarto2nix.mkQuarto {
    patches = [
      ./mermaid-pdf.patch
      # The ipynb renderer nests a Blocks preamble of layout-ncol figures, which
      # pandoc 3.10 rejects in pandoc.Div (manuscript notebook output).
      ./quarto-ipynb-layout.patch
    ];
  };

  # R packages for rendering come from renv.lock; quarto finds them through
  # renderEnv.variables.
  renderEnv = quarto2nix.mkEnv { src = ./.; };

  renderInputs = [
    pkgs.librsvg
    quarto
    pkgs.texliveFull
    pkgs.which
  ];

  renderVariables = renderEnv.variables // {
    LOCALE_ARCHIVE = "${pkgs.glibcLocales}/lib/locale/locale-archive";
    LC_ALL = "en_US.UTF-8";
  };

  # The decks, a project of their own in slides/: each deck executes and
  # renders on its own, for each of its formats.
  slides = quarto2nix.mkProject {
    name = "camillemondon-icscomplex-slides";
    src = ./.;
    root = "slides";
    env = renderEnv;
    inherit quarto;

    nativeBuildInputs = [
      pkgs.librsvg
      pkgs.texliveFull
    ];
  };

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
        renderEnv.R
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
          cp -r --no-preserve=mode ${slides.render.all} $out/slides
        '';
      }
    );

    slides = slides.render.all;
  };

  checks.default = {
    inherit packages;
  };
}
