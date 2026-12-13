#!/usr/bin/env -S python3 -I -B
"""Scratchpad windows slide up off the top of the screen on hide, and back down on show.

umbriel itself only fades scratchpad windows, and an animation shader is clipped to the
window's own rectangle, so the floating windows are really moved instead (animated by
[animation.windows_move]):

  scratch_slide.py hide [<id>...]  slide the given floating windows (default: every shown
                                   scratchpad window) up to the top edge and return once the
                                   slide has mostly played; the caller then hides them.
  scratch_slide.py watch           (autostart) park hidden scratchpad windows at the top that
                                   aren't parked yet, and slide parked ones back to where they
                                   were as soon as they are shown (any way: Mod+Shift+W,
                                   Mod+Tab, window-focus, ...) or leave the scratchpad.

umbriel keeps ~100 px of a floating window on screen, so the hide fade takes the rest.
Saved positions (absolute logical px): $XDG_RUNTIME_DIR/umbriel-scratch-slide.json.
Python callers import this and use hide() / forget().
"""

import fcntl
import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
import umbriel_ipc as ipc  # noqa: E402

RUN = os.environ.get("XDG_RUNTIME_DIR", "/tmp")
STATE = f"{RUN}/umbriel-scratch-slide.json"
SLIDE = 0.14  # s to let the slide-up play before hiding ([animation.windows_move] is 220 ms)
STALE = 2.0   # s; a window slid up but never hidden (hide failed) goes back down after this


class State:
    """{id: {"x", "y", "t"}} under an exclusive lock, written back on exit."""

    def __enter__(self):
        self.lock = open(STATE + ".lock", "w")
        fcntl.flock(self.lock, fcntl.LOCK_EX)
        try:
            with open(STATE) as f:
                self.raw = f.read()
            self.data = json.loads(self.raw)
        except (OSError, ValueError):
            self.raw, self.data = "", {}
        return self.data

    def __exit__(self, *exc):
        text = json.dumps(self.data)  # same format as the file, so unchanged state compares equal
        if text != self.raw:
            with open(STATE + ".tmp", "w") as f:
                f.write(text)
            os.replace(STATE + ".tmp", STATE)
        self.lock.close()


def _usable():
    return {o["name"]: (o["usable_area"]["x"], o["usable_area"]["y"]) for o in ipc.query("outputs")}


def _move(w, x, y, usable):
    ux, uy = usable.get(w["output"], (0, 0))
    ipc.action("window-move-to", anchor="top_left", x=int(x - ux), y=int(y - uy), window=w["id"])


def _park(w, state, usable):
    """Save w's position (unless already saved) and move it up off the screen (clamped)."""
    state.setdefault(w["id"], {"x": w["x"], "y": w["y"]})["t"] = time.time()
    _move(w, w["x"], -2 * w["h"], usable)


def hide(ids=None):
    """Slide floating windows up before they are hidden; returns after SLIDE if any moved."""
    wins = [w for w in ipc.query("windows") if w["floating"] and w["visible"] and not w["minimized"]
            and (w["id"] in ids if ids else w["scratchpad"])]
    if not wins:
        return
    usable = _usable()
    with State() as state:
        for w in wins:
            _park(w, state, usable)
    time.sleep(SLIDE)


def forget(ids):
    """Drop saved positions (e.g. set_layout.py cascades the windows itself on show)."""
    with State() as state:
        for i in ids:
            state.pop(i, None)


def watch():
    lock = open(f"{RUN}/umbriel-scratch-slide-watch.lock", "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return 0  # already running
    seen_hidden = set()  # parked ids seen hidden since parking: shown again -> slide down

    def sync():
        wins = {w["id"]: w for w in ipc.query("windows")}
        # Most events (focus, titles) concern no scratchpad window: skip the lock and file.
        if not any(w["scratchpad"] for w in wins.values()):
            try:
                if os.stat(STATE).st_size <= 2:  # "{}": nothing parked either
                    return
            except FileNotFoundError:
                return
        usable = None
        with State() as state:
            for wid in [i for i in state if i not in wins]:  # closed
                state.pop(wid)
                seen_hidden.discard(wid)
            for wid, w in wins.items():
                if not w["floating"] or w["minimized"]:
                    continue
                if w["scratchpad"] and not w["visible"]:
                    if wid not in state:
                        usable = usable or _usable()
                        _park(w, state, usable)
                    seen_hidden.add(wid)
                elif wid in state and (wid in seen_hidden or time.time() - state[wid]["t"] > STALE):
                    usable = usable or _usable()
                    s = state.pop(wid)
                    seen_hidden.discard(wid)
                    _move(w, s["x"], s["y"], usable)

    while True:
        try:
            sync()
            for _ in ipc.subscribe(["windows"]):
                sync()
        except (OSError, RuntimeError, ValueError, KeyError):
            pass
        time.sleep(1)  # compositor restarting: reconnect


if __name__ == "__main__":
    cmd, args = (sys.argv[1:2] or [""])[0], sys.argv[2:]
    if cmd == "hide":
        hide(args or None)
    elif cmd == "watch":
        sys.exit(watch())
    else:
        sys.exit(__doc__)
