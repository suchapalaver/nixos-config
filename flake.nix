{
  description = "NixOS configuration with Home Manager";

  inputs = {
    # Track Brave separately because browser security releases can reach
    # nixpkgs master before the nixos-unstable channel advances.
    brave-nixpkgs.url = "github:NixOS/nixpkgs/master";
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    home-manager.url = "github:nix-community/home-manager/master";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";
    rust-overlay.url = "github:oxalica/rust-overlay";
    sops-nix.url = "github:Mic92/sops-nix";
  };

  outputs = { self, brave-nixpkgs, nixpkgs, home-manager, rust-overlay, sops-nix, ... }: {
    nixosConfigurations.nixos-dev = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        ({ pkgs, ... }: {
          nixpkgs.overlays = [
            rust-overlay.overlays.default
            (final: _prev: {
              brave = (import brave-nixpkgs {
                inherit (final.stdenv.hostPlatform) system;
                config.allowUnfree = true;
              }).brave.override {
                # Chromium honors the final --disable-features occurrence, so
                # retain the package defaults while disabling Vulkan on Wayland.
                commandLineArgs =
                  "--disable-features=Vulkan,OutdatedBuildDetector,UseChromeOSDirectVideoDecoder --use-webgpu-adapter=opengles";
              };
            })
            (_final: prev: {
              pipx = prev.pipx.overridePythonAttrs (_old: {
                doCheck = false;
              });
            })
          ];
        })

        ./hardware-configuration.nix
        ./configuration.nix

        sops-nix.nixosModules.sops

        home-manager.nixosModules.home-manager
        {
          home-manager.backupFileExtension = "hm-backup";
          home-manager.useGlobalPkgs = true;
          home-manager.useUserPackages = true;
          home-manager.users.joseph = import ./home.nix;
        }
      ];
    };
  };
}
