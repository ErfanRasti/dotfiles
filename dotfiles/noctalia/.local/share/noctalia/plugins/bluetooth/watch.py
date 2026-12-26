"""Usage: watch.py CASE_FILE

Prints the state of Bluetooth, one JSON line per change:
  {"power": true, "devices": [
    {"id": "<address>", "name": "AirPods", "type": "airpods",
     "battery": {"left": [80, false], "right": [82, false], "case": [55, true]}},
    {"id": "<address>", "name": "Mouse", "type": "input-mouse", "battery": {"single": [90, false]}}]}
"power" is null without an adapter; "devices" are the connected ones. "type" is BlueZ's
icon name, or "airpods". "battery" has [level, charging] for each part that's known.

CASE_FILE keeps the last level of the AirPods' case. Sleeps until BlueZ or the AirPods
say something; exits when its reader goes away.

Part of the dotfiles, under the repo's GPL-3.0 license (LICENSE at the repo root).
"""

import json
import os
import select
import subprocess
import sys

import bluez
from airpods import AirPods


def main():
    case_file = sys.argv[1]
    monitor = subprocess.Popen(bluez.MONITOR, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    bus, out = monitor.stdout.fileno(), sys.stdout.fileno()
    pods, rescan, printed = None, True, None
    try:
        while True:
            if rescan:
                rescan = False
                power, devices = bluez.scan()
                device = next((d for d in devices if d["type"] == "airpods"), None)
                if pods and (not device or device["id"] != pods.address):
                    pods.close()
                    pods = None
                if device:
                    pods = pods or AirPods(device["id"], case_file)
                    device["battery"] = pods.battery
            line = json.dumps({"power": power, "devices": devices})
            if line != printed:
                printed = line
                print(line, flush=True)

            wait = pods.connect() if pods else None
            poll = select.poll()
            poll.register(bus, select.POLLIN)
            poll.register(out, 0)  # only POLLERR: the reader is gone
            if pods and pods.sock:
                poll.register(pods.sock, select.POLLIN)
            ready = dict(poll.poll(wait))

            if out in ready:
                return
            if bus in ready:
                chunk = os.read(bus, 65536)
                if not chunk:
                    sys.exit("gdbus monitor exited")
                rescan = bluez.CHANGES.search(chunk)
            if pods and pods.sock and pods.sock.fileno() in ready:
                pods.read()
    finally:
        monitor.kill()


if __name__ == "__main__":
    main()
