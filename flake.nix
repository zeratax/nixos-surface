{
  description = "NixOS configuration for Microsoft Surface Pro 8";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";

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

    littlesnitch-linux = {
      url = "github:noblepayne/littlesnitch-linux-flake";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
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

  outputs = { self, nixpkgs, nixpkgs-unstable, nixos-hardware, disko, niri, quickshell, chaotic-nyx, millennium, littlesnitch-linux, sops-nix, ... }@inputs:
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
            littlesnitch-linux.overlays.default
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
        ./modules/gaming.nix
        ./modules/sops.nix
        ./modules/smb.nix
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
            "${littlesnitch-linux}/modules/littlesnitch.nix"
            ({ config, lib, ... }: {
              services.littlesnitch.enable = true;
              # Upstream 1.1.0 runs the daemon with `--use-cap-sys-admin`, which then applies
              # an internal capability sandbox (a self-capset) that fails with EPERM under
              # systemd's hardening (NoNewPrivileges etc.) — the daemon dies at "raising
              # startup capabilities". Skip that sandbox; systemd's CapabilityBoundingSet
              # still confines it. (Verified: with `--no-capability-sandbox` the daemon
              # clears the capset step and proceeds to load its eBPF program.)
              systemd.services.littlesnitch.serviceConfig.ExecStart = lib.mkForce
                "${config.services.littlesnitch.package}/bin/littlesnitch --daemon --use-cap-sys-admin --no-capability-sandbox";
            })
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
