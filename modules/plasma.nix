# KDE Plasma 6 Wayland configuration
{
  config,
  pkgs,
  lib,
  ...
}: {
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
    maliit-keyboard
    maliit-framework
    appmenu-glib-translator
  ];

  programs.partition-manager.enable = true;

  # Plasma-specific theming
  boot.plymouth.theme = "breeze";
}
