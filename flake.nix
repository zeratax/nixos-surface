{
  description = "NixOS configuration for Microsoft Surface Pro 8";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    # KeePassXC for modules/keepassxc-unlock, which hands the master password
    # only to this exact binary. Locked to the dotfiles flake's nixpkgs
    # revision and patched by dotfiles' patches/keepassxc.nix, so it is the
    # same build home-manager installs. Bump both together.
    nixpkgs-keepassxc.url = "github:NixOS/nixpkgs/nixos-unstable";
    # dotfiles' source, for that patch and pkgs/kp-launch (kp-portal)
    dotfiles = {
      url = "github:zeratax/dotfiles/nixos";
      flake = false;
    };

    nixos-hardware = {
      url = "github:NixOS/nixos-hardware/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    niri = {
      url = "github:sodiboo/niri-flake";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };

    quickshell = {
      url = "github:outfoxxed/quickshell";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };

    chaotic-nyx.url = "github:siryoussef/nyx";

    millennium = {
      url = "github:SteamClientHomebrew/Millennium?dir=packages/nix";
      # Do NOT follow our nixpkgs: millennium pins a specific nixpkgs commit
      # because its bun dependency FOD hash is sensitive to the bun version.
      # Overriding it makes the FOD hash mismatch on any clean build (e.g. CI).
    };

    # Face authentication (PAM) for the Surface IR camera, see modules/sp8-ir.nix.
    visage = {
      url = "github:sovren-software/visage/v0.4.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Determinate Nix: downstream Nix distribution + determinate-nixd daemon,
    # with FlakeHub Cache built in (auth via `sudo determinate-nixd login`).
    # Intentionally NOT `follows`-ing nixpkgs — Determinate warns that doing so
    # causes cache misses for artifacts otherwise served from FlakeHub Cache.
    determinate.url = "https://flakehub.com/f/DeterminateSystems/determinate/*";
  };

  outputs = { self, nixpkgs, nixpkgs-unstable, nixos-hardware, disko, niri, quickshell, chaotic-nyx, millennium, sops-nix, ... }@inputs:
    let
      system = "x86_64-linux";

      pkgs-unstable = import nixpkgs-unstable {
        inherit system;
        config.allowUnfree = true;
      };

      commonModules = [
        ({ config, pkgs, ... }: {
          nixpkgs.overlays = [
            (final: prev: { unstable = pkgs-unstable; })
            niri.overlays.niri
            quickshell.overlays.default
          ];
        })

        # Use Limine module from unstable for secureBoot.autoEnrollKeys/autoGenerateKeys
        ({ ... }: {
          disabledModules = [ "system/boot/loader/limine/limine.nix" ];
          imports = [ "${nixpkgs-unstable}/nixos/modules/system/boot/loader/limine/limine.nix" ];
        })

        # Use plasma-login-manager module from unstable
        ({ ... }: {
          disabledModules = [ "services/display-managers/plasma-login-manager.nix" ];
          imports = [ "${nixpkgs-unstable}/nixos/modules/services/display-managers/plasma-login-manager.nix" ];
        })

        disko.nixosModules.disko
        nixos-hardware.nixosModules.microsoft-surface-pro-intel
        sops-nix.nixosModules.sops

        # Determinate Nix. Keeps the standard NixOS `nix` module working: the
        # generated nix.conf (our nix.settings below) is redirected to
        # /etc/nix/nix.custom.conf and included by the determinate-nixd-managed
        # /etc/nix/nix.conf. FlakeHub Cache is enabled once authenticated with
        # `sudo determinate-nixd login`.
        inputs.determinate.nixosModules.default

        ./disko.nix
        ./hardware-configuration.nix
        ./modules/base.nix
        ./modules/sp8-cameras.nix
        ./modules/surface-modules.nix
        ./modules/pl4.nix
        ./modules/sleep-sshfs.nix
        ./modules/sp8-ir.nix
        ./modules/gaming.nix
        ./modules/sops.nix
        ./modules/smb.nix
        ./modules/keepassxc-unlock
      ];
    in
    {
      nixosConfigurations = {
        # Plasma 6 + Niri — pick session at login
        surface = nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = { inherit inputs; };
          modules = commonModules ++ [
            niri.nixosModules.niri
            ./modules/plasma.nix
            ./modules/niri.nix
            { modules.gaming.enable = true; }
          ];
        };
      };

      # Dev shell
      devShells.${system}.default = nixpkgs.legacyPackages.${system}.mkShell {
        packages = with nixpkgs.legacyPackages.${system}; [
          nixpkgs-fmt
          nil
        ];
      };
    };
}
