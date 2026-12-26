"""Battery of AirPods, over their own protocol (AAP, L2CAP PSM 0x1001), as BlueZ doesn't
know it. Documented by LibrePods: https://github.com/kavishdevar/librepods. This only
subscribes to notifications.

Part of the dotfiles, under the repo's GPL-3.0 license (LICENSE at the repo root).
"""

import json
import socket
import time

PSM = 0x1001
HANDSHAKE = bytes.fromhex("00000400010002000000000000000000")
SUBSCRIBE = bytes.fromhex("040004000f00ffffffffff")
BATTERY = bytes.fromhex("040004000400")
# 0x01 is the single battery of AirPods Max.
PARTS = {0x01: "single", 0x02: "right", 0x04: "left", 0x08: "case"}
CHARGING, DISCONNECTED = 1, 4
TIMEOUT_S = 2
# The link can be up before the AirPods take AAP connections, or another device can hold
# theirs: try again after RETRY_S, then twice as long each time up to MAX_RETRY_S.
RETRY_S, MAX_RETRY_S = 0.5, 60


def parse_battery(packet):
    """{part: [level, charging], or None if it's out of reach}; empty for other packets."""
    parts = {}
    if packet.startswith(BATTERY):  # then a count, and 5 bytes per part
        for i in range(7, len(packet) - 3, 5):
            part, _, level, status = packet[i : i + 4]
            if part in PARTS:
                ok = status != DISCONNECTED and level <= 100
                parts[PARTS[part]] = [level, status == CHARGING] if ok else None
    return parts


class AirPods:
    """Keeps `battery` ({part: [level, charging]}) up to date from connect() and read().

    The case reports only through a pod sitting in it with the lid open. Its last level is
    kept in case_file, so it's still known while the pods are in your ears.
    """

    def __init__(self, address, case_file):
        self.address, self.case_file = address, case_file
        self.sock, self.battery = None, {}
        self.retry_at, self.retry_s = 0, RETRY_S
        try:
            with open(case_file) as f:
                self.battery["case"] = [json.load(f)[address], False]
        except (OSError, ValueError, KeyError):
            pass  # not seen yet

    def connect(self):
        """Connects if it's time to; returns the ms until the next try, None once connected."""
        if not self.sock and time.monotonic() >= self.retry_at:
            s = socket.socket(socket.AF_BLUETOOTH, socket.SOCK_SEQPACKET, socket.BTPROTO_L2CAP)
            try:
                s.settimeout(TIMEOUT_S)
                s.connect((self.address, PSM))
                s.send(HANDSHAKE)
                s.recv(1024)  # its answer; requests sent before it are ignored
                s.send(SUBSCRIBE)
                self.sock, self.retry_s = s, RETRY_S
            except OSError:
                s.close()
                self.retry_at = time.monotonic() + self.retry_s
                self.retry_s = min(2 * self.retry_s, MAX_RETRY_S)
        return None if self.sock else max(0, self.retry_at - time.monotonic()) * 1000

    def read(self):
        try:
            packet = self.sock.recv(1024)
        except OSError:
            packet = b""
        if not packet:  # closed: gone, or taken by another device
            self.close()
            self.retry_at = time.monotonic() + RETRY_S
        for part, value in parse_battery(packet).items():
            old = self.battery.pop(part, None)
            if part == "case":
                if value and (not old or value[0] != old[0]):
                    with open(self.case_file, "w") as f:
                        json.dump({self.address: value[0]}, f)
                elif old and not value:  # out of reach: keep its last level
                    value = [old[0], False]
            if value:
                self.battery[part] = value

    def close(self):
        if self.sock:
            self.sock.close()
            self.sock = None
