# KeePassXC's master password, handed to KeePassXC once per login (see
# keepassxc-unlock.py), so the login is the only unlock and agents running as
# jonaa later in the session can't get it. The password is a system
# credential (TPM + root-only host key); `sudo keepassxc-seal` stores it.
# Without it, or on any refusal, KeePassXC just opens locked (dotfiles:
# services/storagebox, keepassxc-start, which runs this module's KeePassXC
# from /run/current-system/sw/bin).
#
# Known limits. Both need a same-uid process that deliberately attacks this
# within WINDOW seconds of a login, before keepassxc-start asks:
# - It can start this exact KeePassXC itself with a planted Qt plugin
#   (QT_PLUGIN_PATH; LD_PRELOAD, LD_AUDIT and LD_LIBRARY_PATH are refused)
#   and receive the password that way.
# - jonaa is a trusted Nix user (@wheel), which nix.conf(5) calls
#   "essentially equivalent to giving that user root access", so it could
#   also become root and decrypt the credential directly.
{
  config,
  inputs,
  pkgs,
  ...
}: let
  user = "jonaa";
  credential = "/etc/credstore.encrypted/keepassxc-pws";
  state = "/run/keepassxc-unlock";
  home = config.users.users.${user}.home;
  # the only binary the password is sent to (flake.nix: nixpkgs-keepassxc
  # and dotfiles)
  keepassxc =
    import "${inputs.dotfiles}/patches/keepassxc.nix"
    inputs.nixpkgs-keepassxc.legacyPackages.${pkgs.stdenv.hostPlatform.system}.keepassxc;

  server = pkgs.writers.writePython3 "keepassxc-unlock" {
    flakeIgnore = ["E501"];
  } (builtins.readFile ./keepassxc-unlock.py);

  # checks the password against the database first, so a typo can't become
  # the login unlock. Root can't read the sshfs mount, hence the mirror.
  seal = pkgs.writeShellApplication {
    name = "keepassxc-seal";
    runtimeInputs = [pkgs.coreutils keepassxc config.systemd.package];
    text = ''
      if [ "$(id -u)" != 0 ]; then
        echo "Run it as root: sudo keepassxc-seal" >&2
        exit 1
      fi
      db=${home}/.local/share/keepassxc-mirror/pws.kdbx
      pw=$(systemd-ask-password -n --timeout=0 "KeePassXC master password:")
      if ! printf '%s\n' "$pw" | keepassxc-cli db-info -q -k ${home}/Keys/keykeepxc.key "$db" >/dev/null; then
        echo "That doesn't unlock $db, nothing sealed." >&2
        exit 1
      fi
      umask 077
      mkdir -p "$(dirname ${credential})"
      printf '%s' "$pw" | systemd-creds encrypt --with-key=host+tpm2 --name=keepassxc-pws - ${credential}.new
      mv -f ${credential}.new ${credential}
      echo "Sealed. KeePassXC unlocks at the next login."
    '';
  };
in {
  environment.systemPackages = [seal keepassxc];

  systemd.tmpfiles.rules = ["d ${state} 0700 root root -"];

  systemd.sockets.keepassxc-unlock = {
    description = "KeePassXC master password, once per login";
    wantedBy = ["sockets.target"];
    socketConfig = {
      ListenStream = "/run/keepassxc-unlock.sock";
      Accept = true;
      SocketUser = user;
      SocketMode = "0600";
      MaxConnections = 4;
    };
  };

  systemd.services."keepassxc-unlock@" = {
    description = "KeePassXC master password, once per login";
    path = [config.systemd.package];
    environment = {
      KPU_USER = user;
      KPU_CREDENTIAL = credential;
      KPU_STATE = state;
      KPU_WINDOW = "180";
      KPU_KEEPASSXC = "${keepassxc}/bin/.keepassxc-wrapped";
    };
    serviceConfig = {
      ExecStart = "${server}";
      StandardInput = "socket";
      StandardOutput = "socket";
      StandardError = "journal";
      CollectMode = "inactive-or-failed";
      # covers the wait for KeePassXC to start (EXEC_TIMEOUT)
      RuntimeMaxSec = 60;
      # systemd-creds needs the TPM. Keep the default capabilities and no
      # ProtectProc=: reading a non-dumpable process's /proc/<pid>/exe takes
      # CAP_SYS_PTRACE.
      DevicePolicy = "closed";
      DeviceAllow = ["/dev/tpmrm0 rw"];
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ReadWritePaths = [state];
      ProtectHome = true;
      PrivateTmp = true;
      PrivateNetwork = true;
      RestrictAddressFamilies = ["AF_UNIX"];
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectKernelLogs = true;
      ProtectControlGroups = true;
      LockPersonality = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
    };
  };
}
