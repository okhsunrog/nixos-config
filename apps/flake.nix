{
  description = "Framework user applications";
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    rio-src = {
      url = "github:okhsunrog/rio/nixos-main-with-fixes";
      flake = false;
    };
    zen-browser = {
      url = "github:0xc000022070/zen-browser-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixpkgs-apps.url = "github:NixOS/nixpkgs/04906337b6d53e8bb0eaf0470ae9f070a4d4eb55";
    ayugram-plengine = {
      url = "git+https://github.com/okhsunrog/AyuGramDesktop-PLEngine?ref=linux-plengine-7.2&submodules=1";
      inputs.nixpkgs.follows = "nixpkgs-apps";
    };
  };
  outputs =
    {
      nixpkgs,
      rio-src,
      zen-browser,
      ayugram-plengine,
      ...
    }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs {
        inherit system;
        config.allowUnfree = true;
      };
      ayu = ayugram-plengine.packages.${system};
      desktop = {
        chatgpt = pkgs.callPackage ./packages/chatgpt.nix { };
        solidcraft = import ./packages/solidcraft-bin.nix { inherit pkgs; };
        rio = import ./packages/rio.nix {
          inherit pkgs;
          src = rio-src;
        };
        orca-slicer = import ./packages/orca-slicer.nix { inherit pkgs; };
        zen = zen-browser.packages.${system}.beta;
        zen-browser = pkgs.writeShellScriptBin "zen-browser" ''exec zen-beta "$@"'';
        ayugram = ayu.default;
        inherit (ayu) plengine-plugins;
        # Only the system novpn launcher should start this browser.
        yandex =
          pkgs.runCommand "yandex-private"
            { browser = import ./packages/yandex-browser.nix { inherit pkgs; }; }
            ''
              mkdir -p "$out/libexec"
              ln -s "$browser" "$out/libexec/yandex"
            '';
        inherit (pkgs)
          google-chrome
          keepassxc
          nextcloud-client
          easyeffects
          libreoffice
          mpv
          scrcpy
          imv
          ;
      };
      development = {
        inherit (pkgs)
          vscode
          code-cursor
          zed-editor
          jetbrains-toolbox
          gh
          glab
          delta
          git-filter-repo
          ruff
          ;
      };
      apps = desktop // development;
    in
    {
      packages.${system} = apps // {
        framework-apps = pkgs.buildEnv {
          name = "framework-apps";
          paths = builtins.attrValues apps;
          pathsToLink = [
            "/bin"
            "/etc/xdg"
            "/share"
            "/lib/ayugram"
            "/libexec"
          ];
          extraOutputsToInstall = [ "man" ];
        };
      };
    };
}
