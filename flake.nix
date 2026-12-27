{
  description = "jowi personal dev environment";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    tskmstr.url = "github:jowi-dev/tskmstr";

    # Pinned to the claude-plugin-regime branch (sysread/thatch PR 24) for QA of
    # the Claude Code plugin. Revert to "github:sysread/thatch" once it merges.
    thatch.url = "github:sysread/thatch/issue-26-embed-daemon";

    vdiff-nvim = {
      url = "github:jowi-dev/vdiff.nvim";
      flake = false;
    };

    vdiff.url = "github:jowi-dev/vdiff";

    pckr.url = "github:jowi-dev/pckr";

    # pingu: notification daemon that replaces peon-ping. Its flake defines
    # aarch64-darwin, x86_64-linux, and aarch64-linux outputs.
    pingu.url = "github:jowi-dev/pingu";
  };

  outputs = { self, nixpkgs, home-manager, tskmstr, thatch, vdiff-nvim, vdiff, pckr, pingu, ... }:
    let
      systems = {
        darwin = "aarch64-darwin";
        nixos = "x86_64-linux";
      };

      commonModules = [
        ./nix/home/common.nix
      ];

      # Key outputs by the system string (aarch64-darwin, x86_64-linux) so
      # standard resolution (`nix develop` with no attr) works on every machine.
      forEachSystem = f: builtins.listToAttrs (map (system: {
        name = system;
        value = f nixpkgs.legacyPackages.${system};
      }) (builtins.attrValues systems));
    in
    {
      devShells = forEachSystem (pkgs: {
        default = pkgs.mkShell {
          buildInputs = with pkgs.ocamlPackages; [
            pkgs.ocaml
            dune_3
            ocaml-lsp
          ];
        };
      });

      homeConfigurations = {
        "jowi@darwin" = home-manager.lib.homeManagerConfiguration {
          pkgs = nixpkgs.legacyPackages.${systems.darwin};
          extraSpecialArgs = { inherit tskmstr thatch vdiff-nvim vdiff pckr pingu; polymer = null; };
          modules = commonModules ++ [
            {
              home.username = "jowi";
              home.homeDirectory = "/Users/jowi";
            }
          ];
        };

        "jowi@nixos" = home-manager.lib.homeManagerConfiguration {
          pkgs = nixpkgs.legacyPackages.${systems.nixos};
          extraSpecialArgs = { inherit tskmstr thatch vdiff-nvim vdiff pckr pingu; polymer = null; };
          modules = commonModules ++ [
            {
              home.username = "jowi";
              home.homeDirectory = "/home/jowi";
            }
          ];
        };
      };

      packages = forEachSystem (pkgs: {
        j = import ./nix/pkgs/j.nix { inherit pkgs; };
        claude-code = import ./nix/pkgs/claude-code.nix { inherit pkgs; };
        opencode = import ./nix/pkgs/opencode.nix { inherit pkgs; };
      });

      templates = import ./templates/default.nix;
    };
}
