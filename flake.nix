{
  description = "Procheiro clipboard manager and picker toolchain";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/a70507a5bf7d2cf17e49402ec3da4471a4d2867d";

  outputs =
    { self, nixpkgs }:
    let
      lib = nixpkgs.lib;
      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      perSystem = lib.genAttrs supportedSystems (
        system:
        let
          pkgs = import nixpkgs { inherit system; };
          blood = pkgs.callPackage ./nix/blood { };
          procheiro = import ./nix/procheiro.nix {
            inherit pkgs lib blood;
            src = lib.cleanSource ./.;
          };
        in
        {
          packages = {
            default = procheiro.package;
            inherit blood;
            deps = procheiro.deps;
            dev = procheiro.procheiroDev;
            "procheiro-dev" = procheiro.procheiroDev;
          };

          devShells.default = procheiro.devShell;

          checks = {
            core = procheiro.coreCheck;
            procheiro = procheiro.packageCheck;
          };

          apps = {
            default = {
              type = "app";
              program = "${procheiro.package}/bin/procheiro";
            };
            build = {
              type = "app";
              program = "${procheiro.apps.build}/bin/procheiro-build";
            };
            check = {
              type = "app";
              program = "${procheiro.apps.check}/bin/procheiro-check";
            };
            gallery = {
              type = "app";
              program = "${procheiro.apps.gallery}/bin/procheiro-gallery";
            };
            preview = {
              type = "app";
              program = "${procheiro.apps.preview}/bin/procheiro-preview";
            };
          };
        }
      );
    in
    {
      packages = lib.mapAttrs (_: value: value.packages) perSystem;
      devShells = lib.mapAttrs (_: value: value.devShells) perSystem;
      checks = lib.mapAttrs (_: value: value.checks) perSystem;
      apps = lib.mapAttrs (_: value: value.apps) perSystem;
    };
}
