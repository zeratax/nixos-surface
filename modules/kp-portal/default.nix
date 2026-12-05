# Secret portal backend on top of KeePassXC (see kp-portal.py). Chromium and
# Electron apps (Claude desktop, Signal) get their encryption key from the
# Secret portal; this serves it from KeePassXC over one long-lived connection.
# It runs under its own compiled parent (dotfiles pkgs/kp-launch), so
# KeePassXC can remember it as "python3 started by kp-portal-launch".
{
  inputs,
  pkgs,
  ...
}: let
  name = "org.freedesktop.impl.portal.desktop.kpportal";
  bin = pkgs.writers.writePython3Bin "kp-portal" {
    libraries = [pkgs.python3Packages.secretstorage];
    flakeIgnore = ["E501"];
  } (builtins.readFile ./kp-portal.py);
  launch = import "${inputs.dotfiles}/pkgs/kp-launch" {
    inherit pkgs;
    name = "kp-portal-launch";
    argv = ["${bin}/bin/kp-portal"];
  };
  kp-portal = pkgs.runCommand "kp-portal" {} ''
    mkdir -p $out/share/xdg-desktop-portal/portals $out/share/dbus-1/services
    ln -s ${bin}/bin $out/bin
    cat > $out/share/xdg-desktop-portal/portals/kp-portal.portal <<PORTAL
    [portal]
    DBusName=${name}
    Interfaces=org.freedesktop.impl.portal.Secret;
    PORTAL
    cat > $out/share/dbus-1/services/${name}.service <<SERVICE
    [D-BUS Service]
    Name=${name}
    Exec=/bin/false
    SystemdService=kp-portal.service
    SERVICE
  '';
in {
  xdg.portal.extraPortals = [kp-portal];

  systemd.user.services.kp-portal = {
    description = "Secret portal backend on KeePassXC";
    partOf = ["graphical-session.target"];
    serviceConfig = {
      Type = "dbus";
      BusName = name;
      ExecStart = "${launch}/bin/kp-portal-launch";
      Restart = "on-failure";
    };
  };
}
