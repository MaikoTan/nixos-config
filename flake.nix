{
  description = "Maiko's NixOS Config";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    flake-parts.url = "github:hercules-ci/flake-parts";

    nixos-hardware.url = "github:NixOS/nixos-hardware/master";

    nixos-wsl = {
      url = "github:nix-community/NixOS-WSL/main";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    plasma-manager = {
      url = "github:nix-community/plasma-manager";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    vscode-server = {
      url = "github:nix-community/nixos-vscode-server";
      inputs.flake-parts.follows = "flake-parts";
    };

    angrr = {
      url = "github:linyinfeng/angrr";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    randamu = {
      url = "github:MaikoTan/randamu";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    code-insiders = {
      url = "github:iosmanthus/code-insiders-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    wechat-devtools = {
      url = "github:MaikoTan/wechat-devtools";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    hermes-agent = {
      url = "github:NousResearch/hermes-agent";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-parts.follows = "flake-parts";
        home-manager.follows = "home-manager";
      };
    };

    nix-claude-code = {
      url = "github:ryoppippi/nix-claude-code";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    statix = {
      url = "github:oppiliappan/statix";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
    };

    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    statue = {
      url = "github:MaikoTan/statue";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Google Antigravity CLI (agy); its overlay exposes pkgs.google-antigravity-cli.
    antigravity-nix = {
      url = "github:jacopone/antigravity-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs@{ flake-parts, nixpkgs, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [ "x86_64-linux" ];

      imports = [ ./treefmt.nix ];

      perSystem = { pkgs, ... }: {
        checks.statix =
          pkgs.runCommandLocal "statix-check"
            {
              src = ./.;
              nativeBuildInputs = [ pkgs.statix ];
            }
            ''
              statix check ${./.} --config ${./.}/.statix.toml
              touch $out
            '';
      };

      flake =
        let
          rime-patched-pkgs = import ./lib/rime-patched-pkgs.nix { inherit nixpkgs; };

          # 顺序即优先级：第三方 -> 本地 -> 第三方，不可随意重排。
          overlays = [
            inputs.angrr.overlays.default
            inputs.statix.overlays.default
            inputs.antigravity-nix.overlays.default
          ]
          ++ import ./overlays { inherit rime-patched-pkgs; }
          ++ [
            inputs.nix-claude-code.overlays.default
          ];

          nixpkgsConfig = {
            allowUnfree = true;
            allowUnfreePredicate = _: true;
          };

          nixosModule = {
            nixpkgs.overlays = overlays;
            nixpkgs.config = nixpkgsConfig;
          };

        in
        {
          devShells.x86_64-linux.default =
            let
              shellPkgs = import nixpkgs {
                system = "x86_64-linux";
                config = {
                  allowUnfree = true;
                };
              };
            in
            shellPkgs.mkShell {
              buildInputs = with shellPkgs; [
                nixVersions.latest
                nixos-rebuild
                fish
                nixfmt
                cachix
                direnv
              ];
            };

          nixosConfigurations = {
            company = nixpkgs.lib.nixosSystem {
              system = "x86_64-linux";
              specialArgs = { inherit inputs; };
              modules = [
                nixosModule
                ./machines/company/config.nix
              ];
            };

            wsl = nixpkgs.lib.nixosSystem {
              system = "x86_64-linux";
              specialArgs = { inherit inputs; };
              modules = [
                nixosModule
                ./machines/wsl/config.nix
              ];
            };

            nixos-vm = nixpkgs.lib.nixosSystem {
              system = "x86_64-linux";
              specialArgs = { inherit inputs; };
              modules = [
                nixosModule
                # qemu-vm 模块在 machines/nixos-vm/config.nix 中导入，
                # 提供 system.build.vm（nixos-rebuild build-vm）与虚拟化选项。
                ./machines/nixos-vm/config.nix
              ];
            };

            # Rescue system for the spare 7.6G partition (nvme0n1p2). Built
            # without nixosModule on purpose: no overlays and no unfree config,
            # so it stays buildable even when those are what break the main
            # configuration.
            rescue = nixpkgs.lib.nixosSystem {
              system = "x86_64-linux";
              # The shared nix module unconditionally imports angrr via
              # inputs, so specialArgs must be provided even though the
              # rescue system keeps maiko.nix.gc disabled.
              specialArgs = { inherit inputs; };
              modules = [
                ./machines/rescue/config.nix
              ];
            };
          };

          homeConfigurations = {
            # Per-machine home-manager configs, keyed by user@hostname.
            # home-manager switch --flake .#maiko@company  (on the company machine)
            # home-manager switch --flake .#maiko@nixos   (in WSL)
            #
            # The shared module set (./modules/home-manager) is imported fully
            # on every machine; machine-specific parts are toggled via maiko.hm.*.
            "maiko@company" = inputs.home-manager.lib.homeManagerConfiguration {
              pkgs = import nixpkgs {
                system = "x86_64-linux";
                config = nixpkgsConfig;
                inherit overlays;
              };
              extraSpecialArgs = { inherit inputs; };
              modules = [
                ./modules/home-manager
                ./machines/company/home.nix
              ];
            };

            "maiko@wsl" = inputs.home-manager.lib.homeManagerConfiguration {
              pkgs = import nixpkgs {
                system = "x86_64-linux";
                config = nixpkgsConfig;
                inherit overlays;
              };
              extraSpecialArgs = { inherit inputs; };
              modules = [
                ./modules/home-manager
                # Desktop / Android stay off on WSL (defaults).
              ];
            };
          };
        };
    };
}
