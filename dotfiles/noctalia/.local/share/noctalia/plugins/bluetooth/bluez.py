"""What BlueZ knows: the adapter, the connected devices and their battery.

Part of the dotfiles, under the repo's GPL-3.0 license (LICENSE at the repo root).
"""

import json
import re
import subprocess

AIRPODS_UUID = "74ec2172-0bad-4d01-8f77-997b2be0722a"  # their accessory protocol
MONITOR = ["gdbus", "monitor", "--system", "--dest", "org.bluez"]
# What in MONITOR's output is worth a new scan. Devices a search finds aren't: they are
# announced (InterfacesAdded) with Connected and ServicesResolved false.
CHANGES = re.compile(
    rb"'(Connected|ServicesResolved)': <true>|PropertiesChanged .*'Connected'"
    rb"|'Percentage'|org\.bluez\.Adapter1|name org\.bluez "
)


def scan():
    """(power, connected devices), as in watch.py's output; AirPods come first."""
    try:
        out = subprocess.run(
            ["busctl", "--json=short", "call", "org.bluez", "/",
             "org.freedesktop.DBus.ObjectManager", "GetManagedObjects"],
            capture_output=True, check=True, timeout=10).stdout  # fmt: skip
        objects = json.loads(out)["data"][0].values()
    except (subprocess.SubprocessError, ValueError):
        objects = ()  # BlueZ isn't running
    power, devices = None, []
    for interfaces in objects:
        if adapter := interfaces.get("org.bluez.Adapter1"):
            power = power or adapter["Powered"]["data"]
        dev = {k: v["data"] for k, v in interfaces.get("org.bluez.Device1", {}).items()}
        if dev.get("Connected"):
            airpods = AIRPODS_UUID in dev.get("UUIDs", ())
            battery = interfaces.get("org.bluez.Battery1")
            devices.append({
                "id": dev["Address"],
                "name": dev["Alias"],
                "type": "airpods" if airpods else dev.get("Icon", ""),
                "battery": {"single": [battery["Percentage"]["data"], False]} if battery else {},
            })  # fmt: skip
    return power, sorted(devices, key=lambda d: (d["type"] != "airpods", d["name"]))
