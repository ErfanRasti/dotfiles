"""Nautilus setup from inside its process, following matugen live.

- Icons: Adwaita-Matugen (made by ~/.config/matugen/scripts/folder_icons.py), for Nautilus
  only; switching it away and back on changes makes GTK and Nautilus redraw their icons.
- Colors: GTK 4 reads ~/.config/gtk-4.0/gtk.css only at startup, so reload it on changes.
- Folders: FOLDER_ICONS sets folder icons; Nautilus ignores them in the sidebar, so the
  sidebar rows of those folders get the icons' symbolic versions here.
- Bookmarks: made from ~/.config/gtk-3.0/bookmarks-template on the first run.
- Resident: held so it keeps running when no window is open (see the nautilus service).
- umbriel: another app opening a folder here only adds or switches a tab; the window stays
  on its workspace or in the scratchpad. An open request or tab change while no Nautilus
  window has focus (so not Ctrl+T or a click) has toggle_app.py bring the window over.
"""

import json
import os
import socket
import subprocess

import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
from gi.repository import Gdk, Gio, GLib, GObject, Gtk, Nautilus  # noqa: E402

ICON_THEME = "Adwaita-Matugen"
ICONS = os.path.join(GLib.get_user_data_dir(), "icons", ICON_THEME)
CSS = os.path.join(GLib.get_user_config_dir(), "gtk-4.0", "gtk.css")
GTK3 = os.path.join(GLib.get_user_config_dir(), "gtk-3.0")
FOLDER_ICONS = {"Desktop": "user-desktop", "programs": "folder-programs"}  # under $HOME
UMBRIEL = os.environ.get("UMBRIEL_SOCKET") or os.path.join(
    GLib.get_user_runtime_dir(), f"umbriel-{os.environ.get('WAYLAND_DISPLAY', 'wayland-0')}.sock")
TOGGLE_APP = os.path.expanduser("~/.config/umbriel/scripts/toggle_app.py")

APP = Gio.Application.get_default()
APP.hold()
_follow = 0  # pending follow() timer


def descendants(widget):
    child = widget.get_first_child()
    while child:
        yield child
        yield from descendants(child)
        child = child.get_next_sibling()


def follow():  # Nautilus opens in its active window; umbriel has its new title by now
    global _follow
    _follow = 0
    try:
        with socket.socket(socket.AF_UNIX) as s:
            s.connect(UMBRIEL)
            s.sendall(b'{"cmd": "windows"}\n')
            wins = json.loads(s.makefile("rb").readline() or b"{}").get("ok") or []
    except (OSError, ValueError):
        return GLib.SOURCE_REMOVE
    mine = [w for w in wins if w.get("pid") == os.getpid()]
    window = APP.get_active_window()
    if window and not any(w.get("active") for w in mine):
        title = window.get_title()
        wid = next((w["id"] for w in mine if w.get("title") == title),
                   mine[0]["id"] if len(mine) == 1 else None)
        if wid:
            Gio.Subprocess.new([TOGGLE_APP, f"--window={wid}", "org.gnome.Nautilus", "nautilus"],
                               Gio.SubprocessFlags.NONE)
    return GLib.SOURCE_REMOVE


def schedule_follow(*_):  # once, 150 ms after an open request or a tab change
    global _follow
    if not _follow:
        _follow = GLib.timeout_add(150, follow)


APP.connect("open", schedule_follow)  # xdg-open, gio open, `nautilus PATH`: even if already shown


class NautilusTheme(GObject.GObject, Nautilus.MenuProvider):
    def __init__(self):
        super().__init__()
        display = Gdk.Display.get_default()
        self._settings = Gtk.Settings.get_for_display(display)
        if os.path.isdir(ICONS):  # made on matugen's first run
            self._settings.props.gtk_icon_theme_name = ICON_THEME
        self._css = Gtk.CssProvider()
        Gtk.StyleContext.add_provider_for_display(
            display, self._css, Gtk.STYLE_PROVIDER_PRIORITY_USER + 1)
        self._pending = 0
        self._watched = []  # monitors and list models, kept alive
        for path in (os.path.dirname(CSS), os.path.join(ICONS, "scalable")):
            self._watch(Gio.File.new_for_path(path).monitor_directory(Gio.FileMonitorFlags.NONE),
                        "changed", self._on_changed)

        self._sidebar_icons = {}
        for name, icon in FOLDER_ICONS.items():
            folder = Gio.File.new_for_path(os.path.join(GLib.get_home_dir(), name))
            if folder.query_exists():
                folder.set_attribute_string("metadata::custom-icon-name", icon, 0)
                self._sidebar_icons[folder.get_uri()] = Gio.ThemedIcon.new(f"{icon}-symbolic")
        self._watch(Gtk.Window.get_toplevels(), "items-changed",
                    lambda *_: GLib.idle_add(self._scan_windows))  # once their widgets exist

        if not os.path.exists(os.path.join(GTK3, "bookmarks")):
            subprocess.run([os.path.join(GTK3, "scripts", "generate_bookmarks.sh"),
                            os.path.join(GTK3, "bookmarks-template")], check=False)

    def _watch(self, obj, signal, callback):
        obj.connect(signal, callback)
        self._watched.append(obj)

    def _on_changed(self, *_):  # matugen writes many files in a row: wait for the last
        if self._pending:
            GLib.source_remove(self._pending)
        self._pending = GLib.timeout_add(300, self._reload)

    def _reload(self):
        self._pending = 0
        if os.path.isfile(CSS):
            self._css.load_from_path(CSS)
        if os.path.isdir(ICONS):
            self._settings.props.gtk_icon_theme_name = "hicolor"
            self._settings.props.gtk_icon_theme_name = ICON_THEME
        return GLib.SOURCE_REMOVE

    def _scan_windows(self):  # watch each window's sidebar for (re)built rows, tabs for new ones
        for window in Gtk.Window.get_toplevels():
            for found in descendants(window):
                kind = type(found).__name__  # unbound types keep their GType name: AdwTabView
                if kind not in ("NautilusSidebar", "AdwTabView") or hasattr(found, "_hooked"):
                    continue
                found._hooked = True  # on the widget, so it goes with it (a set kept closed windows)
                if kind == "AdwTabView":
                    found.connect("notify::selected-page", schedule_follow)  # new or existing tab
                    continue
                for widget in descendants(found):
                    if isinstance(widget, Gtk.ListBox):
                        self._watch(widget.observe_children(), "items-changed",
                                    lambda rows, *_: self._fix_rows(rows))
                        self._fix_rows(widget.observe_children())
        return GLib.SOURCE_REMOVE

    def _fix_rows(self, rows):
        for row in rows:
            if type(row).__name__ == "NautilusSidebarRow":
                icon = self._sidebar_icons.get(row.props.uri)
                if icon and not (row.props.start_icon and icon.equal(row.props.start_icon)):
                    row.props.start_icon = icon
