# Take the storage-box sshfs mount (home-manager user unit
# storagebox-keepass.service, KeePassXC's database) down before suspend and
# bring it back after resume.
#
# Why: the PM freezer stops sshfs while another task (KeePassXC, a
# `mountpoint` check) waits in request_wait_answer [fuse] for it. That task
# sits in D state, can't be frozen, and every suspend attempt fails after 20 s
# ("tasks refusing to freeze", -EBUSY) and retries, so the laptop seems dead
# until one attempt lands. Aborting the FUSE connection while everything still
# runs fails those requests first, so the waiters return and can be frozen.
#
# Ordered before sleep.target, so it runs before systemd-suspend.service starts
# freezing anything. StopWhenUnneeded stops it once sleep.target goes inactive
# after resume, and that stop restarts the mount. The script never stat()s the
# mountpoint (a stat on the dead mount is itself what hangs) and only restarts
# the unit if it was running before sleep.
{pkgs, ...}: let
  user = "jonaa";
  unit = "storagebox-keepass.service";
  mountpoint = "/home/${user}/mnt/keepass";
  marker = "/run/sleep-sshfs-restart";

  systemctlUser = "${pkgs.systemd}/bin/systemctl --machine=${user}@.host --user";

  # Nothing here may wait on sshfs: a wedged sshfs ignores SIGTERM and its
  # ExecStop (fusermount -u) fails with EBUSY, so a plain `systemctl stop`
  # held the first version of this hook until its timeout (2026-12-22).
  pre = pkgs.writeShellScript "sleep-sshfs-pre" ''
    rm -f ${marker}
    if ${systemctlUser} is-active --quiet ${unit}; then
      touch ${marker}
    fi

    # Field 3 of mountinfo is the mount's st_dev "0:<minor>"; the minor names
    # its FUSE connection. Aborting it fails every pending and future request
    # at once (ENOTCONN), without asking sshfs, so no task stays in D state.
    dev=$(${pkgs.gawk}/bin/awk -v mp=${mountpoint} '$5 == mp { print $3 }' /proc/self/mountinfo)
    if [ -n "$dev" ]; then
      abort=/sys/fs/fuse/connections/''${dev#*:}/abort
      [ -e "$abort" ] && echo 1 > "$abort"
    fi

    # Queue the stop first so Restart=on-failure can't respawn the killed
    # sshfs, then kill it outright instead of waiting for SIGTERM.
    ${systemctlUser} stop --no-block ${unit}
    ${systemctlUser} kill --signal=SIGKILL ${unit} 2>/dev/null

    # An aborted mount can stay behind ("Transport endpoint is not connected")
    # and the unit's mkdir -p fails on it at the next start. Usually the stop
    # has already removed it, so check again first.
    if ${pkgs.gawk}/bin/awk -v mp=${mountpoint} '$5 == mp { found = 1 } END { exit !found }' /proc/self/mountinfo; then
      ${pkgs.util-linux}/bin/umount --lazy --no-canonicalize ${mountpoint} || true
    fi

    # Must succeed: if ExecStart fails, systemd never runs ExecStop, and the
    # mount stays down after resume.
    exit 0
  '';

  post = pkgs.writeShellScript "sleep-sshfs-post" ''
    if [ -e ${marker} ]; then
      rm -f ${marker}
      # --no-block: Wi-Fi isn't back yet; the unit's Restart= retries ssh.
      ${systemctlUser} start --no-block ${unit}
    fi
  '';
in {
  systemd.services.sleep-sshfs = {
    description = "Unmount the storage-box sshfs across suspend";
    before = ["sleep.target"];
    wantedBy = ["sleep.target"];
    unitConfig.StopWhenUnneeded = true;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = pre;
      ExecStop = post;
      # Every step above is non-blocking; this is only a backstop.
      TimeoutStartSec = 10;
    };
  };
}
