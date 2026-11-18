"""kp-portal: xdg-desktop-portal Secret backend on top of KeePassXC.

Chromium/Electron apps get their os_crypt key from the Secret portal. KDE's
backend lives in ksecretd, which is off since KWallet stores into KeePassXC,
and oo7-portal opens a new D-Bus connection per request, so KeePassXC's
per-connection access confirmation never sticks. This keeps one connection
for the whole login and unlocks items, so KeePassXC asks once.

Keys are stored like KWallet's migrated portal secrets: label
"xdg-desktop-portal/<app_id>", attributes server=xdg-desktop-portal,
user=<app_id>, type=base64, value = base64 of the raw key bytes. So the keys
ksecretd handed out before still come back unchanged.
"""

import base64
import os
import sys
import threading
import time

import secretstorage
from jeepney import HeaderFields, MatchRule, MessageType, new_error, new_method_return
from jeepney.bus_messages import message_bus
from jeepney.io.blocking import open_dbus_connection

NAME = "org.freedesktop.impl.portal.desktop.kpportal"
PATH = "/org/freedesktop/portal/desktop"
IFACE = "org.freedesktop.impl.portal.Secret"
FOLDER = "xdg-desktop-portal"
PROMPT_TIMEOUT = 15 * 60  # time to answer KeePassXC (apps restored at login wait); a prompt that never completes must not hang us forever
STARTUP_WAIT = 90  # KeePassXC waits up to 30 s for its mount, then opens the database
INTROSPECT = f"""<node>
 <interface name="{IFACE}">
  <method name="RetrieveSecret">
   <arg type="o" name="handle" direction="in"/>
   <arg type="s" name="app_id" direction="in"/>
   <arg type="h" name="fd" direction="in"/>
   <arg type="a{{sv}}" name="options" direction="in"/>
   <arg type="u" name="response" direction="out"/>
   <arg type="a{{sv}}" name="results" direction="out"/>
  </method>
  <property name="version" type="u" access="read"/>
 </interface>
</node>"""


def log(msg):
    print(f"kp-portal: {msg}", file=sys.stderr, flush=True)


class Store:
    """One Secret Service connection to KeePassXC for the whole login."""

    def __init__(self):
        self.conn = secretstorage.dbus_init()
        self.lock = threading.Lock()
        self.col = None

    def collection(self):
        # alias lookup only: creating a collection would make KeePassXC open
        # its "new database" wizard. Kept, so items share one Secret Service
        # session; looked up again after any error (e.g. KeePassXC restarted)
        if self.col is None:
            self.col = secretstorage.collection.get_collection_by_alias(self.conn, "default")
        return self.col

    def key(self, app_id):
        with self.lock:
            # at login apps can ask before KeePassXC is up or has its database
            # open: wait for it rather than fail (the app would fall back)
            deadline = time.monotonic() + STARTUP_WAIT
            while True:
                try:
                    return self._key(app_id)
                except (secretstorage.exceptions.SecretServiceNotAvailableException,
                        secretstorage.exceptions.ItemNotFoundException):
                    self.col = None
                    if time.monotonic() > deadline:
                        raise
                    time.sleep(1)
                except Exception:
                    self.col = None
                    raise

    def _key(self, app_id):
        col = self.collection()
        if col.is_locked() and col.unlock(timeout=PROMPT_TIMEOUT):
            raise RuntimeError("KeePassXC unlock dismissed")
        attrs = {"server": FOLDER, "user": app_id}
        items = list(col.search_items(attrs))
        if items:
            item = items[0]
            # KeePassXC keeps items locked per client until it confirms
            if item.is_locked():
                item.unlock(timeout=PROMPT_TIMEOUT)
            if item.is_locked():
                raise RuntimeError("denied in KeePassXC")
            return base64.b64decode(item.get_secret(), validate=True)
        key = os.urandom(64)
        col.create_item(f"{FOLDER}/{app_id}", dict(attrs, type="base64"),
                        base64.b64encode(key), content_type="text/plain")
        log(f"created a key for {app_id!r}")
        return key


def portal_owner(ctl):
    # on its own connection: waiting for a reply on the serving one could
    # swallow an incoming call
    reply = ctl.send_and_get_reply(message_bus.GetNameOwner("org.freedesktop.portal.Desktop"))
    return reply.body[0] if reply.header.message_type == MessageType.method_return else None


def handle(ctl, store, msg):
    hdr = msg.header.fields
    member, iface = hdr.get(HeaderFields.member), hdr.get(HeaderFields.interface)
    if iface == "org.freedesktop.DBus.Introspectable" and member == "Introspect":
        return new_method_return(msg, "s", (INTROSPECT,))
    if iface == "org.freedesktop.DBus.Properties" and member in ("Get", "GetAll"):
        if member == "Get":
            return new_method_return(msg, "v", (("u", 1),))
        return new_method_return(msg, "a{sv}", ({"version": ("u", 1)},))
    if iface != IFACE or member != "RetrieveSecret":
        return new_error(msg, "org.freedesktop.DBus.Error.UnknownMethod", "s", (f"{iface}.{member}",))
    _handle, app_id, fd, _options = msg.body
    # only xdg-desktop-portal may ask: it vouches for the app_id
    if hdr.get(HeaderFields.sender) != portal_owner(ctl):
        fd.close()
        return new_error(msg, "org.freedesktop.DBus.Error.AccessDenied", "s", ("only xdg-desktop-portal",))
    raw = fd.to_raw_fd()
    try:
        if not app_id:
            log("refused a request without an app id")
            return new_method_return(msg, "ua{sv}", (2, {}))
        try:
            key = store.key(app_id)
        except Exception as e:  # never the key itself in here
            log(f"{app_id!r}: {type(e).__name__}: {e}")
            return new_method_return(msg, "ua{sv}", (2, {}))
        try:
            view = memoryview(key)
            while view:
                view = view[os.write(raw, view):]
        except OSError as e:
            log(f"{app_id!r}: writing the key failed: {e}")
            return new_method_return(msg, "ua{sv}", (2, {}))
        return new_method_return(msg, "ua{sv}", (0, {}))
    finally:
        os.close(raw)


def main():
    store = Store()
    bus = open_dbus_connection(bus="SESSION", enable_fds=True)
    ctl = open_dbus_connection(bus="SESSION")
    # dbus-broker delivers the call that activated us before RequestName's
    # reply, and waiting for a reply drops other messages: catch them
    with bus.filter(MatchRule(type="method_call"), bufsize=1000) as early:
        reply = bus.send_and_get_reply(message_bus.RequestName(NAME, 4))  # do not queue
        pending = list(early)
    if reply.body[0] != 1:
        sys.exit(f"kp-portal: could not own {NAME}")
    log("ready")
    while True:
        msg = pending.pop(0) if pending else bus.receive()
        if msg.header.message_type != MessageType.method_call:
            continue
        if msg.header.fields.get(HeaderFields.path) != PATH:
            bus.send(new_error(msg, "org.freedesktop.DBus.Error.UnknownObject", "s", ("no such object",)))
            continue
        bus.send(handle(ctl, store, msg))


if __name__ == "__main__":
    main()
