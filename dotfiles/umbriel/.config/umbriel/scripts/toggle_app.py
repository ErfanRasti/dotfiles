#!/usr/bin/env python3
"""App toggle, using umbriel's default scratchpad.

Usage: toggle_app.py [options] <app-id> <command...> [options]
Options: --float[=WxH]  --force-float[=WxH]  --center  --window=ID
The options go before <app-id> or at the very end (they are then not passed to <command>).
--window=ID only shows window ID here (never hides it, starts nothing); Nautilus' theme.py
  extension uses it to bring Nautilus over when another app opens a folder in it.
--float opens the app floating and centered, WxH of the screen (default 0.65x0.7).
--force-float does the same on every toggle, not only at launch: the window is floated (even
  if it was tiled or a window rule placed it), sized to WxH and centered before it goes into
  the scratchpad and again when it comes back, so it always shows up the same.
--center puts the window (when floating) back in the middle of its output on every toggle,
  even after it was moved by hand, so a dropdown always shows up in the same place.
Only the window this script started is toggled (its id is kept in $XDG_RUNTIME_DIR/toggle_app/);
other windows of the app are left alone.
  not open               -> start <command> (in the workspace's layout, or floating with --float)
  focused on a workspace -> put it into the scratchpad (Mod+Shift+W shows the scratchpad)
  in the scratchpad      -> (shown or hidden) move it out to the current workspace and focus it
  on another workspace   -> bring it to the current workspace and focus it
  on this workspace      -> focus it

umbriel's move actions act on the FOCUSED window, so every move first makes sure the target
really has focus and otherwise does nothing (never moves some other window by mistake).

No in-between motion: every step goes straight to umbriel's socket (well under a millisecond
each), so the whole burst (focus on the other workspace, move, switch back) lands inside one
frame. The workspace the window came from never shows up and nothing slides there and back;
only the window's own pop out / pop in animation plays.

Scratchpad windows get a forced title bar (config/rules.toml); dropping it on the way out
animated the bar shrinking away. So it is turned off (config/toggle_app.toml) while the
window moves out or in, and comes back for the scratchpad view.
"""

import os
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import umbriel_ipc as ipc  # noqa: E402
import scratch_slide  # noqa: E402

STATE = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "toggle_app")
FLOAT = (0.65, 0.7)  # default --float size, as fractions of the screen
BAR_RULE = os.path.expanduser("~/.config/umbriel/config/toggle_app.toml")
HIDE_ANIM = 0.4  # s; keep the bar off this long after hiding (windows_out is 130 ms)


def act(name, **args):
    return ipc.action(name, **args)


def write_atomic(path, text):
    with open(path + ".tmp", "w") as f:
        f.write(text)
    os.replace(path + ".tmp", path)


def bar_off(app_id):
    """Turn <app_id>'s title bar off now (the file watcher alone takes ~150 ms)."""
    write_atomic(BAR_RULE, f"# {os.getpid()}\n[[window_rule]]\nmatch.app_id = '^{app_id}$'\n"
                           'title_bar = "off"\n')
    act("config-reload")


def bar_restore(pid):
    """Drop the rule, unless a newer run (<pid> differs) owns it now and restores it itself."""
    try:
        with open(BAR_RULE) as f:
            if f.readline() != f"# {pid}\n":
                return
    except OSError:
        return
    write_atomic(BAR_RULE, "")
    act("config-reload")


def focused_id():
    try:
        return (ipc.query("focused-window") or {}).get("id")
    except (RuntimeError, OSError):
        return None


def focus(wid):
    """Focus <wid>; True once umbriel reports it focused (focus is normally applied at once)."""
    act("window-focus", window=wid)
    for _ in range(50):  # safety net only: at most ~50 ms
        if focused_id() == wid:
            return True
        time.sleep(0.001)
    return False


def pad_shown():
    return sum(1 for w in ipc.query("windows") if w["scratchpad"] and w["visible"])


def place_after(wid, anchor):
    """Scrolling layout: move <wid> (focused, in its own column) to the column right after
    <anchor>, the window that was focused before, instead of wherever it landed (the end)."""
    if not anchor:
        return
    cols = {w["id"]: w for w in ipc.query("windows")}
    me, ref = cols.get(wid), cols.get(anchor)
    if not me or not ref or me["floating"] or ref["floating"] or me["workspace"] != ref["workspace"]:
        return
    gap = me["column"] - ref["column"]
    if gap > 1:
        for _ in range(gap - 1):
            act("column-move-left")
    elif gap < 0:  # left of the anchor (restored to this workspace): step over it
        for _ in range(-gap):
            act("column-move-right")


def bring(wid, cur, anchor, scrolling):
    """With <wid> focused: move it to workspace <cur>, stay there, and slot it after <anchor>."""
    act("window-move-to-workspace", workspace=cur)
    act("workspace-switch", workspace=cur)
    if focus(wid) and scrolling:
        place_after(wid, anchor)


def wait_for(wid, ok):
    """Poll <wid> until ok(window) (at most ~1 s); return the window, or None."""
    for _ in range(100):
        w = next((x for x in ipc.query("windows") if x["id"] == wid), None)
        if w and ok(w):
            return w
        time.sleep(0.01)
    return None


def fit(wid, size, force=False):
    """Float <wid>, resize it to <size> (fractions of its output) and center it.
    Without <force>, a window that is already floating is left as it is."""
    if not focus(wid):  # the resize actions work on the focused window
        return
    w = wait_for(wid, lambda w: True)
    if not w:
        return
    if not w["floating"]:
        act("window-toggle-floating", window=wid)
    elif not force:
        return  # a window rule already floated, sized and placed it: never tile it back
    out = next(o for o in ipc.query("outputs") if o["name"] == w["output"])["logical_size"]
    ow, oh = out["width"], out["height"]
    tw, th = size[0] * ow, size[1] * oh
    # Only relative resizes exist, and right after floating the window may still report its
    # tiled size. So measure once it is floating and its size held still for 8 polls (~80 ms),
    # nudge it, and measure again. Stop when it is close or stops moving (a terminal snaps
    # to whole rows and never lands exactly).
    prev = last = None
    still = 0

    def held(w):
        nonlocal prev, still
        cur = (w["w"], w["h"])
        still = still + 1 if cur == prev else 0
        prev = cur
        return w["floating"] and still >= 7

    for _ in range(3):
        prev, still = None, 0
        w = wait_for(wid, held)
        if not w or prev == last:
            break
        last = prev
        dw, dh = tw - w["w"], th - w["h"]
        if abs(dw) < 2 and abs(dh) < 2:
            break
        act("window-modify-width-right", delta=round(dw / ow, 4))
        act("window-modify-height-down", delta=round(dh / oh, 4))
    recenter(wid)


def recenter(wid):
    """Move <wid> to the middle of its output (no focus needed; a no-op on tiled windows)."""
    act("window-move-to", anchor="center", x=0, y=0, window=wid)


def spawn(cmd, app_id, state, windows, size, force, center):
    """Start <cmd> and save the id of the window it opens as the one to toggle (floated if <size>)."""
    before = {w["id"] for w in windows}
    subprocess.run(["umbriel", "msg", "spawn", *cmd], check=False)
    for _ in range(300):  # up to ~30 s, for a slow cold start
        new = [w["id"] for w in ipc.query("windows")
               if w["id"] not in before and w["app_id"] == app_id and not w["parent"]]
        if new:
            os.makedirs(STATE, exist_ok=True)
            with open(state, "w") as f:
                f.write(new[0])
            if size:
                fit(new[0], size, force)
            if center:
                recenter(new[0])
            return
        time.sleep(0.1)


def main():
    args, size, force, center, window = sys.argv[1:], None, False, False, None
    usage = ("usage: toggle_app.py [--float[=WxH]] [--force-float[=WxH]] [--center] "
             "[--window=ID] <app-id> <command...> [options]")

    def option(a):
        """Apply <a> if it is one of ours; False otherwise."""
        nonlocal size, force, center, window
        name, _, val = a.partition("=")
        if a == "--center":
            center = True
        elif name == "--window" and val:
            window = val
        elif name in ("--float", "--force-float"):
            size = tuple(map(float, val.split("x"))) if val else FLOAT
            force = force or name == "--force-float"
        else:
            return False
        return True

    while args and args[0].startswith("--"):
        if not option(args.pop(0)):
            sys.exit(usage)
    # Also accepted at the very end of the line (after <command...>): stripped off the command.
    while len(args) > 2 and option(args[-1]):
        args.pop()
    if len(args) < 2:
        sys.exit(usage)
    app_id, cmd = args[0], args[1:]
    state = os.path.join(STATE, app_id)

    windows = ipc.query("windows")
    tracked = window
    if not tracked:
        try:
            with open(state) as f:
                tracked = f.read()
        except OSError:
            pass
    target = next((w for w in windows if w["id"] == tracked), None)
    if target is None:
        return None if window else spawn(cmd, app_id, state, windows, size, force, center)

    ws = next(w for w in ipc.query("workspaces") if w["focused"])
    cur, scrolling = ws["index"], ws["layout"] == "scrolling"

    wid, pad = target["id"], target["scratchpad"]
    # The window focused on screen right now. (The windows list's "focused" flag is per
    # workspace, so it is true for one window on every workspace: never use it for this.)
    anchor = focused_id()
    if center:  # before any move, so it comes in (or hides) already in place, without a jump
        recenter(wid)
    hiding = anchor == wid and not pad and not window

    if hiding:
        bar_off(app_id)  # slides away without gaining the scratchpad bar
        if force:  # goes into the scratchpad floating, at its size, in the middle
            fit(wid, size, True)
        scratch_slide.hide([wid])  # up off the screen first, if floating
        act("window-move-to-scratchpad")
        pid = os.getpid()
        if os.fork() == 0:  # restore after the hide animation, without blocking the key
            os.setsid()
            time.sleep(HIDE_ANIM)
            bar_restore(pid)
            os._exit(0)
    elif pad:
        # Restoring needs the scratchpad shown; remember whether it was, so it can be hidden
        # again instead of leaving the other scratchpad windows open over the workspace.
        shown = pad_shown()
        bar_off(app_id)
        wait_for(wid, lambda w: not w["title_bar"])  # dropped while hidden: no visible resize
        try:
            if not focus(wid):  # reveals it in the scratchpad
                return
            # Not window-restore-from-scratchpad: that goes via its saved workspace and the
            # view slides over and back. A silent move never switches workspaces.
            act("window-move-to-workspace-silent", workspace=cur)
            if shown == 0 and pad_shown() != 0:
                act("scratchpad-toggle")
            if force:  # comes back floating at its size, even if it was tiled or resized
                fit(wid, size, True)
            elif focus(wid) and scrolling:
                place_after(wid, anchor)
        finally:
            bar_restore(os.getpid())
    elif target["workspace"] != ws["id"]:
        if focus(wid):
            bring(wid, cur, anchor, scrolling and not force)
    else:
        focus(wid)
    if hiding:
        return
    if force:  # floated, sized and centered where it landed (already done for the scratchpad)
        if not pad:
            fit(wid, size, True)
    elif center:  # once more where it landed (another output, title bar dropped)
        recenter(wid)


if __name__ == "__main__":
    main()
