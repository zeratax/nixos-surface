# Base system configuration shared across all desktop environments
{
  config,
  pkgs,
  lib,
  inputs,
  ...
}: {
  # ===========================================================================
  # SYSTEM
  # ===========================================================================

  networking.hostName = "surface";
  networking.networkmanager.enable = true;

  time.timeZone = "Europe/Berlin";

  i18n.defaultLocale = "en_US.UTF-8";
  i18n.extraLocaleSettings = {
    LC_ADDRESS = "de_DE.UTF-8";
    LC_IDENTIFICATION = "de_DE.UTF-8";
    LC_MEASUREMENT = "de_DE.UTF-8";
    LC_MONETARY = "de_DE.UTF-8";
    LC_NAME = "de_DE.UTF-8";
    LC_NUMERIC = "de_DE.UTF-8";
    LC_PAPER = "de_DE.UTF-8";
    LC_TELEPHONE = "de_DE.UTF-8";
    LC_TIME = "de_DE.UTF-8";
  };

  # ===========================================================================
  # BOOT
  # ===========================================================================

  boot = {
    loader = {
      systemd-boot.enable = false;
      efi.canTouchEfiVariables = true;
      limine.enable = true;
      limine.secureBoot.enable = true;
      limine.secureBoot.autoGenerateKeys = true;
      limine.secureBoot.autoEnrollKeys.enable = true;
      limine.secureBoot.autoEnrollKeys.extraArgs = ["--microsoft"];
      timeout = 3;
    };

    initrd = {
      systemd.enable = true;
      systemd.tpm2.enable = true;
      luks.devices.cryptroot.crypttabExtraOpts = ["tpm2-device=auto" "tpm2-pcrs=7"];
    };

    kernelParams = [
      "quiet"
      "splash"
      "i915.enable_psr=0"
    ];

    plymouth.enable = true;

    tmp.useTmpfs = false;

    # The nixos-hardware Surface-patched kernel (linux-6.18.13) fails to build its
    # Rust support under 26.05's rustc 1.95.0: "error loading target specification:
    # custom targets are unstable and require -Zunstable-options" (rust-lang/rust#151729
    # — rustc changed custom-target loading; this older kernel's Rust support predates
    # it). Kernel Rust is optional and unused here, so disable it to unblock the build.
    kernelPatches = [
      {
        name = "disable-kernel-rust";
        patch = null;
        structuredExtraConfig.RUST = lib.mkForce lib.kernel.no;
      }
    ];
  };

  # ===========================================================================
  # SURFACE HARDWARE
  # ===========================================================================

  hardware.graphics = {
    enable = true;
    enable32Bit = true;
  };

  # Surface Pro 8 cameras via libcamera (simple pipeline + soft ISP):
  # - rear (ov13858) streams, but no autofocus: the kernel logs
  #   "OVTID858:00: Unknown VCM type 17", so no lens driver is bound
  # - front (ov5693) streams only if runtime PM is off before first open
  #   (udev rule in sp8-cameras.nix)
  # - IR (VD55G0) unsupported
  # See: https://github.com/linux-surface/linux-surface/discussions/1354
  #
  # Per-sensor soft-ISP tuning (colour matrices); without it libcamera falls
  # back to uncalibrated.yaml. libcamera looks up <path>/simple/<sensor>.yaml.
  environment.sessionVariables.LIBCAMERA_IPA_CONFIG_PATH = "${./camera-tuning}";
  services.pipewire.wireplumber.extraConfig."10-libcamera" = {
    "wireplumber.profiles" = {
      main = {
        "monitor.libcamera" = "required";
      };
    };
  };

  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
  };

  # ===========================================================================
  # AUDIO (PipeWire)
  # ===========================================================================

  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    wireplumber.enable = true;
    # Don't flip BT headsets to HSP/HFP when an app opens a mic: input is the
    # built-in mic, and HFP drops output to mono mSBC.
    wireplumber.extraConfig."11-bluetooth-no-autoswitch" = {
      "wireplumber.settings" = {
        "bluetooth.autoswitch-to-headset-profile" = false;
      };
    };
  };

  services.pulseaudio.enable = false;
  security.rtkit.enable = true;

  # ===========================================================================
  # POWER & FIRMWARE
  # ===========================================================================

  services.power-profiles-daemon.enable = true;
  services.fwupd.enable = true;
  services.thermald.enable = true;

  # ===========================================================================
  # NIX
  # ===========================================================================

  nix = {
    settings = {
      experimental-features = ["nix-command" "flakes"];
      auto-optimise-store = true;
      trusted-users = ["root" "@wheel"];
      substituters = [
        "https://cache.nixos.org"
        "https://nix-community.cachix.org"
        "https://niri.cachix.org"
      ];
      trusted-public-keys = [
        "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
        "niri.cachix.org-1:Wv0OmO7PsuocRKzfDoJ3mulSl7Z6oezYhGhR+3W2964="
      ];
    };

    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 14d";
    };
  };

  nixpkgs.config.allowUnfree = true;

  # ===========================================================================
  # CORE PACKAGES
  # ===========================================================================

  environment.systemPackages = with pkgs; [
    vim
    wget
    curl
    htop
    btop
    file
    unzip
    zip
    p7zip
    lm_sensors
    pciutils
    usbutils
    libwacom
    surface-control
    sbctl
    libcamera
    sops
    ssh-to-age
  ];

  # ===========================================================================
  # PROGRAMS
  # ===========================================================================

  programs.git.enable = true;

  programs.firefox = {
    enable = true;
    preferences = {
      "widget.use-xdg-desktop-portal.file-picker" = 1;
    };
  };

  # ===========================================================================
  # SERVICES
  # ===========================================================================

  services.printing.enable = true;

  services.openssh.enable = false;

  services.tailscale = {
    enable = true;
    openFirewall = true;
  };

  programs.kdeconnect.enable = true;

  # ===========================================================================
  # SECURITY
  # ===========================================================================

  networking.firewall.enable = true;

  security.sudo = {
    enable = true;
    wheelNeedsPassword = true;
  };

  security.polkit.enable = true;

  # ===========================================================================
  # USERS
  # ===========================================================================

  users.users.jonaa = {
    isNormalUser = true;
    extraGroups = ["wheel" "networkmanager" "video" "input" "dialout"];
    initialPassword = "changeme";
  };

  # Keep ModemManager from probing USB-serial adapters used for MCU
  # flashing -- its AT-command probes break the ESP32 bootloader handshake.
  services.udev.extraRules = ''
    SUBSYSTEM=="tty", ATTRS{idVendor}=="1a86", ENV{ID_MM_DEVICE_IGNORE}="1"
    SUBSYSTEM=="tty", ATTRS{idVendor}=="10c4", ENV{ID_MM_DEVICE_IGNORE}="1"
    SUBSYSTEM=="tty", ATTRS{idVendor}=="0403", ENV{ID_MM_DEVICE_IGNORE}="1"
    SUBSYSTEM=="tty", ATTRS{idVendor}=="303a", ENV{ID_MM_DEVICE_IGNORE}="1"
  '';

  # ===========================================================================
  # FONTS
  # ===========================================================================

  fonts = {
    enableDefaultPackages = true;
    packages = with pkgs; [
      noto-fonts
      noto-fonts-cjk-sans
      noto-fonts-color-emoji
      liberation_ttf
      nerd-fonts.fira-code
      nerd-fonts.jetbrains-mono
      inter
    ];
    fontconfig.defaultFonts = {
      serif = ["Noto Serif"];
      sansSerif = ["Inter" "Noto Sans"];
      monospace = ["JetBrainsMono Nerd Font" "FiraCode Nerd Font"];
    };
  };

  # ===========================================================================
  # COMPATIBLITY
  # ===========================================================================

  services.flatpak.enable = true;

  services.gvfs.enable = true;

  # ===========================================================================
  # STATE VERSION
  # ===========================================================================

  system.stateVersion = "25.11";
}
