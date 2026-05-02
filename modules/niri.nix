# Niri + Quickshell Wayland compositor configuration
# Used alongside Plasma — select "Niri" at the login screen
{ config, pkgs, lib, inputs, ... }:

{
  # ===========================================================================
  # NIRI COMPOSITOR
  # ===========================================================================

  programs.niri = {
    enable = true;
    package = pkgs.niri-unstable;
  };



  # ===========================================================================
  # ENVIRONMENT
  # ===========================================================================

  environment.sessionVariables = {
    NIXOS_OZONE_WL = "1";
    QT_QPA_PLATFORM = "wayland";
    QT_QPA_PLATFORMTHEME = "qt6ct";
    QT_WAYLAND_DISABLE_WINDOWDECORATION = "1";
    GDK_BACKEND = "wayland,x11";
    MOZ_ENABLE_WAYLAND = "1";
    XDG_SESSION_TYPE = "wayland";
  };

  # ===========================================================================
  # PACKAGES (niri-specific tools not provided by Plasma)
  # ===========================================================================

  environment.systemPackages = with pkgs; [
    # Xwayland (for Steam, etc.)
    xwayland-satellite-unstable

    # Shell & bar
    quickshell

    # Launchers
    fuzzel
    wofi

    # Screen utilities
    grim
    slurp
    swappy
    wl-clipboard

    # Terminal
    foot
    kitty

    # System tray & utilities
    networkmanagerapplet
    blueman
    pavucontrol

    # GTK theming
    adw-gtk3
    nwg-look

    # Qt theming (for niri session)
    qt6Packages.qt6ct
    qt6.qtwayland
    qt6.qtwebsockets # hassio plugin

    # Wallpaper
    swaybg

    # Lock screen
    swaylock-effects

    # Idle daemon
    swayidle

    # Image viewer
    imv

    # PDF viewer
    zathura
  ];

  # ===========================================================================
  # SERVICES
  # ===========================================================================

  services.gnome.gnome-keyring.enable = true;
  services.udisks2.enable = true;
  services.gvfs.enable = true;

  # GTK theming (apps will pick this up)
  programs.dconf.enable = true;

  # ===========================================================================
  # XDG DESKTOP PORTALS
  # ===========================================================================

  xdg.portal = {
    enable = true;
    extraPortals = with pkgs; [
      xdg-desktop-portal-gtk
      xdg-desktop-portal-gnome
    ];
    config.niri = {
      default = [ "gnome" "gtk" ];
    };
  };
}
