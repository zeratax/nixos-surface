# KDE Plasma 6 Wayland configuration
{
  config,
  pkgs,
  lib,
  ...
}: {
  imports = [./kp-portal];

  services.desktopManager.plasma6.enable = true;

  services.displayManager.plasma-login-manager = {
    enable = true;
    package = pkgs.unstable.kdePackages.plasma-login-manager;
  };

  xdg.portal = {
    enable = true;
    extraPortals = [
      pkgs.kdePackages.xdg-desktop-portal-kde
      pkgs.xdg-desktop-portal-gtk
    ];
    # Secret portal (Chromium/Electron apps' encryption key) from KeePassXC,
    # via ./kp-portal. KDE's own one lives in ksecretd, which is off since
    # kwalletd6 stores into KeePassXC (dotfiles kwalletrc). This file replaces
    # Plasma's kde-portals.conf, so it repeats its lines.
    config.kde = {
      default = [ "kde" ];
      "org.freedesktop.impl.portal.Settings" = [ "kde" "gtk" ];
      "org.freedesktop.impl.portal.Secret" = [ "kp-portal" ];
    };
  };

  environment.systemPackages = with pkgs; [
    kdePackages.ark
    kdePackages.kate
    kdePackages.kcalc
    kdePackages.spectacle
    kdePackages.konsole
    kdePackages.dolphin
    kdePackages.gwenview
    kdePackages.okular
    kdePackages.filelight
    appmenu-glib-translator
  ];

  programs.partition-manager.enable = true;

  # Plasma-specific theming
  boot.plymouth.theme = "breeze";
}
