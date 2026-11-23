"""Hand KeePassXC's master password to KeePassXC itself, once per login.

One root process per connection (keepassxc-unlock.socket, Accept=yes); the
connection is stdin/stdout. The client is keepassxc-start's last step: it
reads one status line and, on "ok", puts the connection on its stdin and
execs KeePassXC with --pw-stdin. The password is only sent once that same
process (same pidfd) runs the KeePassXC binary and has made itself
non-dumpable, so no other process ever holds it and same-uid processes can't
read it from /proc or a core dump.

"ok" goes out at most once per local graphical logind session, within
WINDOW seconds of its start, and only to a peer in KeePassXC's autostart
unit (that last check only stops accidents: same-uid processes can move
themselves into that cgroup). Anything else gets "no <reason>" and
keepassxc-start opens the database locked. Every decision is logged to the
journal, never the password.
"""

import fcntl
import json
import os
import pwd
import select
import socket
import struct
import subprocess
import sys
import time

USER = os.environ["KPU_USER"]
CREDENTIAL = os.environ["KPU_CREDENTIAL"]
STATE = os.environ["KPU_STATE"]
WINDOW = float(os.environ["KPU_WINDOW"])
# exact store path from the system config: any user can build some other
# /nix/store/*-keepassxc-*/bin/keepassxc that drops dumpable itself
KEEPASSXC = os.environ["KPU_KEEPASSXC"]
UNIT = "app-org.keepassxc.KeePassXC@autostart.service"
# the easy ways to load a library into the genuine binary
INJECTING = (b"LD_PRELOAD=", b"LD_AUDIT=", b"LD_LIBRARY_PATH=")
SO_PEERPIDFD = 77  # Linux 6.5
EXEC_TIMEOUT = 30  # for KeePassXC to start, after "ok"


class No(Exception):
    pass


def log(msg):
    print(f"keepassxc-unlock: {msg}", file=sys.stderr, flush=True)


def run(*argv):
    return subprocess.run(argv, capture_output=True, text=True, timeout=10, check=True).stdout


def pid_of(pidfd):
    """The pid a pidfd refers to, -1 once that process has exited."""
    with open(f"/proc/self/fdinfo/{pidfd}") as f:
        for line in f:
            if line.startswith("Pid:"):
                return int(line.split()[1])
    return -1


def cgroup(pid):
    with open(f"/proc/{pid}/cgroup") as f:
        return f.read().strip().removeprefix("0::")


def peer(conn, uid):
    """The connecting process: its pidfd and pid."""
    _, peer_uid, _ = struct.unpack("3i", conn.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12))
    if peer_uid != uid:
        raise No(f"peer uid {peer_uid}")
    pidfd = conn.getsockopt(socket.SOL_SOCKET, SO_PEERPIDFD)
    pid = pid_of(pidfd)
    want = f"/user.slice/user-{uid}.slice/user@{uid}.service/app.slice/{UNIT}"
    if pid <= 0:
        raise No("peer already gone")
    where = cgroup(pid)
    if pid_of(pidfd) != pid:
        raise No(f"pid {pid} exited during the check")
    if where != want:
        raise No(f"pid {pid} runs in {where}")
    return pidfd, pid


def graphical_session(uid):
    """Id and age (s) of the user's newest local session on seat0."""
    newest = None
    for s in json.loads(run("loginctl", "list-sessions", "--json=short")):
        if s["uid"] != uid or s["class"] != "user" or s["seat"] != "seat0":
            continue
        props = dict(
            line.split("=", 1)
            for line in run(
                "loginctl", "show-session", s["session"],
                "--property=Remote", "--property=State", "--property=TimestampMonotonic",
            ).splitlines()
        )
        if props["Remote"] != "no" or props["State"] not in ("active", "online"):
            continue
        started = int(props["TimestampMonotonic"])
        if newest is None or started > newest[1]:
            newest = (s["session"], started)
    if newest is None:
        raise No("no local session on seat0")
    return newest[0], time.monotonic() - newest[1] / 1e6


def claim(session):
    """Take this session's one answer, or refuse if it is used up."""
    answered = f"{STATE}/answered"
    try:
        with open(answered) as f:
            if f.read() == session:
                raise No(f"session {session} already got its answer")
    except FileNotFoundError:
        pass
    with open(f"{answered}.new", "w") as f:
        f.write(session)
        f.flush()
        os.fsync(f.fileno())
    os.replace(f"{answered}.new", answered)


def decrypt():
    r = subprocess.run(
        ["systemd-creds", "decrypt", "--name=keepassxc-pws", CREDENTIAL, "-"],
        capture_output=True, timeout=10,
    )
    if r.returncode != 0 or not r.stdout:
        raise No(f"decrypting {CREDENTIAL} failed: {r.stderr.decode(errors='replace').strip()}")
    if b"\n" in r.stdout:
        raise No("the sealed password contains a newline")
    return r.stdout


def wait_for_keepassxc(pidfd, pid, uid):
    """Until the peer runs KeePassXC and is non-dumpable (its /proc files
    then belong to root), so only KeePassXC itself can read the password."""
    deadline = time.monotonic() + EXEC_TIMEOUT
    exe = None
    while time.monotonic() < deadline:
        try:
            exe = os.readlink(f"/proc/{pid}/exe")
            dumpable = os.stat(f"/proc/{pid}/mem").st_uid == uid
        except FileNotFoundError:
            raise No(f"pid {pid} exited before KeePassXC was up")
        if pid_of(pidfd) != pid:
            raise No(f"pid {pid} exited before KeePassXC was up")
        if exe == KEEPASSXC and not dumpable:
            with open(f"/proc/{pid}/environ", "rb") as f:
                injecting = [v.split(b"=")[0].decode() for v in f.read().split(b"\0") if v.startswith(INJECTING)]
            if injecting:
                raise No(f"pid {pid} runs KeePassXC with {', '.join(injecting)} set")
            if pid_of(pidfd) != pid:
                raise No(f"pid {pid} exited before KeePassXC was up")
            return
        # returns early if the process exits (the pidfd becomes readable)
        select.select([pidfd], [], [], 0.02)
    raise No(f"pid {pid} wasn't a non-dumpable KeePassXC after {EXEC_TIMEOUT} s (runs {exe})")


def main():
    conn = socket.socket(fileno=0)
    try:
        uid = pwd.getpwnam(USER).pw_uid
        pidfd, pid = peer(conn, uid)
        with open(f"{STATE}/lock", "w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            session, age = graphical_session(uid)
            if age > WINDOW:
                raise No(f"session {session} started {age:.0f} s ago (limit {WINDOW:.0f} s)")
            claim(session)
            # before "ok": after it, the client is KeePassXC waiting for a line
            secret = decrypt()
    except No as e:
        log(f"refused: {e}")
        conn.sendall(f"no {e}\n".encode())
        return
    except Exception as e:  # anything unexpected is a refusal too
        log(f"refused: {type(e).__name__}: {e}")
        conn.sendall(b"no internal error\n")
        return

    conn.sendall(b"ok\n")
    try:
        wait_for_keepassxc(pidfd, pid, uid)
        if cgroup(pid) != f"/user.slice/user-{uid}.slice/user@{uid}.service/app.slice/{UNIT}":
            raise No(f"pid {pid} left KeePassXC's unit")
        conn.sendall(secret + b"\n")
        log(f"unlocked KeePassXC (pid {pid}) for session {session}, {age:.0f} s after its start")
    except Exception as e:
        # KeePassXC (if it is one) reads EOF and asks for the password itself
        log(f"answered ok to pid {pid} but sent no password: {e}")


main()
