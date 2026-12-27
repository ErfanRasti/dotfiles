# ERS' dotfiles

<div align="center">
  <img src="https://readme-typing-svg.demolab.com?font=Fira+Code&size=30&duration=3000&pause=1000&color=F73B49&center=true&multiline=true&random=true&width=435&lines=ERS'+Dotfiles" alt="Typing SVG" />
</div>

<img width="2560" height="1600" alt="whole-system-niri" src="https://github.com/user-attachments/assets/e112a7c6-74c2-48d4-8783-a739b2d90842" />
<img width="1920" height="1080" alt="whole-system" src="https://github.com/user-attachments/assets/1be282e2-bc54-4777-aa9e-099131fe0080" />

Configs for an Arch Linux or NixOS laptop running Hyprland, niri, Umbriel, MangoWM and GNOME. Everything takes its colors from the current wallpaper through matugen. Each folder in `dotfiles/` is a GNU Stow package, so you can install all of it or a single app.

## Layout

```
dotfiles/                stow packages, one per app
dotfiles/nixos-config/   NixOS + Home Manager flake
rootfs/                  system files copied to / by install-rootfs.sh
hooks/                   pre-commit hook scripts
install.sh               Arch installer (packages, stow, services, plugins)
install-rootfs.sh        root-level setup (services, swap, hibernation, Plymouth)
```

## What's inside

| Area | Packages |
| --- | --- |
| Compositors | `hypr` (Hyprland, hypridle, hyprlock, hyprpaper, hyprsunset), `niri`, `umbriel`, `mangowm`, `pypr` |
| Desktop shells and bars | `noctalia`, `DankMaterialShell`, `hyprpanel`, `ashell`, `waybar`, `hypr-dock`, `nwg-dock-hyprland` |
| Launchers and notifications | `rofi`, `vicinae`, `swaync`, `swayosd`, `clipse` |
| Terminals | `kitty`, `ghostty`, `ptyxis`, `waveterm` |
| Shells | `zsh`, `fish`, `bash`, `environment.d` |
| Multiplexers | `tmux` (submodule), `sesh`, `herdr` |
| Editors | `nvim` (submodule), `zed`, `micro` |
| Theming | `matugen` (colors from the wallpaper), `gtk`, `qt`, `waypaper`, `wallpapers` (submodule) |
| Files and media | `yazi`, `nautilus`, `templates`, `zathura`, `mpv`, `cava`, `spicetify`, `fum`, `television` |
| System tools | `btop`, `fastfetch`, `gitfetch`, `better-control`, `gpu-screen-recorder`, `libinput-gestures`, `ydotool`, `podman` |
| AI | `ollama`, `opencode` |
| Other | `zen-browser`, `conda`, `apps` (wrappers and desktop entries), `scripts` (helper commands), `nixos-config` (NixOS flake) |

## Install on Arch

```sh
sudo pacman -S --needed git base-devel
git clone --depth 1 --recurse-submodules https://github.com/ErfanRasti/dotfiles ~/dotfiles
cd ~/dotfiles
./install.sh          # add -ns to also install DankMaterialShell, Noctalia and Vicinae
./install-rootfs.sh   # optional, needs sudo, edits fstab and mkinitcpio
```

`install.sh` installs paru and the pacman, AUR and Flatpak packages, stows every package, loads the Ptyxis settings, enables the user services (ydotoold, hypridle, hyprpolkitagent, gpu-screen-recorder-ui), and sets up fish (tide prompt, fzf.fish, bass), yazi plugins and tmux plugins. Each section also works when pasted on its own.

`install-rootfs.sh` copies `rootfs/` to `/` and enables its services: powertop auto-tune at boot, Bluetooth wakeup from suspend, and a suspend override. It then makes a 32 GB Btrfs swapfile in its own `@swap` subvolume, sets up hibernation to it, and installs Plymouth. Read it before running: it assumes a LUKS root at `/dev/mapper/root` and rewrites `/etc/fstab` and `/etc/mkinitcpio.conf`.

To use a single package:

```sh
cd ~/dotfiles/dotfiles
stow nvim
```

## Install on NixOS

The flake in `dotfiles/nixos-config/.config/nixos-config` builds both the system and the home environment.

```sh
cd ~/dotfiles/dotfiles && stow nixos-config
cd ~/.config/nixos-config
cp identity.nix.example identity.nix          # set username and hostname
cp /etc/nixos/hardware-configuration.nix host/
sudo nixos-rebuild switch --flake path:.#<hostname>
home-manager switch --flake path:.#<username>
```

`identity.nix` and `hardware-configuration.nix` are gitignored, so the flake has to be built with `path:`. After the first build, the fish aliases do the same: `rebuild`, `rebuild-boot`, `hms` (Home Manager), `update-flake` and `nixclear` (garbage-collect, then rebuild the boot entries).

### System (`host/`)

- Secure Boot with lanzaboote. The first rebuild creates the keys, and the next reboot enrolls them if the firmware is in Setup Mode. Plymouth boot splash.
- ly as the display manager. GNOME, Hyprland, niri and Umbriel as sessions.
- Hyprland plugins without hyprpm: hyprbars and a patched hyprspace built against the installed Hyprland, and upstream's prebuilt hyprglass.
- GPU drivers, PipeWire audio, Bluetooth, networking and firewall, fonts and the system theme.
- Power: suspend on a short power-button press, USB input devices kept awake, Bluetooth adapters allowed to wake the laptop.
- Swap and hibernation, Nix garbage collection and store optimization.
- Location through GeoClue, with a small agent that follows GNOME's Location switch.

### Home (`home-manager/`)

- User packages, Flatpaks (updated whenever `flake.lock` changes), and GTK/Qt/icon/cursor themes.
- GNOME extensions, and every GNOME Circle app, read from the Circle team's own list so it follows Circle on each `nix flake update`.
- Nautilus extensions not in nixpkgs: actions-for-nautilus, admin, checksums, image converter, share.
- Spotify with Spicetify: a slimmed Comfy theme plus adblock, cover expand, full-screen display, keyboard shortcuts and shuffle+.
- Web apps (WhatsApp, Instagram) as Chromium app windows, and desktop entries for Chrome, Edge and VS Code.
- Meet-Mic: a virtual microphone that mixes the laptop mic with Spotify, for playing music into calls.
- Claude Code settings, plugin marketplaces and plugins, plus graphify and CodeGraph.
- MATLAB (one launcher per release in `~/matlab/<release>`), Mathematica and COMSOL.

## Desktop

### Compositors

`hypr` is the Hyprland config, written in Lua and split into files under `config/`. Set `DESKTOP_SHELL` in `hyprland.lua` to `noctalia`, `dms` or `standalone` (waybar, swaync, swayosd, hyprpaper, hypridle and rofi), then press `Super+Shift+R`; `reload_config.sh` stops the old programs and starts the new ones. It uses the scrolling layout, Hyprland 0.57's glow, wobbly windows and motion blur (`config/features.lua`), hyprlock, hypridle (plus a "coffee" profile that locks and turns the screen off but never suspends), hyprsunset, and scripts for screenshots, monitor switching, show-desktop, weather and asking before quitting.

`niri` is the niri config in KDL, split the same way, with Noctalia as the shell (DMS is one `include` away). Scripts toggle apps in and out of a scratchpad workspace and switch center-focus mode.

`umbriel` configures [Umbriel](https://docs.noctalia.dev/umbriel/), Noctalia's compositor. It has four layouts per workspace (scrolling, dwindle, master, stacking), a glass window shader, an audio-reactive wave border on Spotify, tab groups, scratchpads (`toggle_app.py` summons or hides an app, optionally floating and centered), focus and move scripts that understand tabs and scratchpads, and Python watchers that add title bars in stacking mode and open new windows inside the focused tab group.

`mangowm` is the MangoWM (dwl-based) config. `pypr` is pyprland for Hyprland, with scratchpads for a terminal, yazi, fum, btop, nvtop and the network, Bluetooth and volume panels.

### Shells, bars and docks

- `noctalia`: Noctalia shell settings, plugins from its catalog (Arch updates, calendar, audio visualizer, sticky notes, to-do, USB drives, keep-awake, keybind cheatsheet, web search and more), and five local plugins written in Luau:
  - `bluetooth`: a Bluetooth icon that slides out a device's battery when it connects and on hover, including AirPods and their case (read over their own protocol).
  - `desktop-icons`: Windows-style desktop icons (Home, Trash, pinned apps and `~/Desktop`) with vim keys, drag and drop, rename, copy/cut/paste, trash, search and preview.
  - `media`: the turning cover of the playing song with little bars bouncing on it; the title slides out on hover.
  - `privacy`: dots that light up when an app uses the screen, camera, microphone or location.
  - `week-weather`: a small forecast for the desktop and lock screen, from Noctalia's weather cache.

  Scripts add a battery line to the lock screen, fix lock-screen widgets after resume and fit the widget layout to the current monitor.
- `DankMaterialShell`: DMS settings, widget layout and plugins (battery alerts, desktop weather, pomodoro, emoji launcher). `dms-fit` scales DMS's UI to each monitor, and `dms-widgets-fit` places the desktop widgets from a tracked layout.
- `hyprpanel`, `ashell`, `waybar`: standalone bars. Waybar has separate Hyprland and niri configs and scripts for caps lock, camera use, network and Bluetooth toggles, and restarting itself when its config changes.
- `hypr-dock`, `nwg-dock-hyprland`: docks for Hyprland.

### Launchers, notifications and helpers

- `rofi`: launcher, power menu, clipboard history with image previews, emoji picker and window switcher. Applets cover apps-as-root, battery and charge threshold, brightness, media player, power profile, quicklinks, screenshots, touchpad and ScreenPad modes, and volume. The keybindings menu lists the running compositor's binds (Hyprland, niri or Umbriel).
- `vicinae`: a Raycast-style launcher.
- `swaync`: notification center with sounds and quick toggles for Wi-Fi, Bluetooth, airplane mode, dark mode, hypridle and hyprsunset.
- `swayosd`: volume and brightness popups.
- `clipse`: clipboard manager, TUI and GUI.
- `libinput-gestures`: touchpad gestures. `ydotool`: a user service for `ydotoold`.

### Theming

`matugen` generates colors from the wallpaper and writes them into Hyprland, hyprlock, niri, Umbriel, MangoWM, GTK 3/4, Qt 5/6, kitty, ghostty, waybar, swaync, swayosd, rofi, btop, yazi, television, zathura, cava, ashell, micro, starship, OBS, opencode, zed, Spicetify, vicinae, tmux, Neovim and Zen (pywalfox). Its scripts then reload the apps that don't watch their files (GTK, kitty, zathura, Spicetify), and `folder_icons.py` builds Papirus-Matugen and Adwaita-Matugen icon themes with folders recolored to the palette. `waypaper` runs matugen after every wallpaper change. Noctalia has its own template list, and a pre-commit hook keeps the two in sync.

`gtk` and `qt` set the toolkit themes and use the matugen colors through qt5ct/qt6ct. `gtk` also builds the file-chooser bookmarks from a template. `wallpapers` is a submodule of pixel-art wallpapers.

## Apps

### Terminals and shells

- `kitty`, `ghostty`, `ptyxis` (dconf dump, loaded by `install.sh`), `waveterm`.
- `zsh`: oh-my-zsh with powerlevel10k, autosuggestions, fast syntax highlighting, zsh-autocomplete, vi mode and fzf.
- `fish`: zoxide, the tide prompt, fzf.fish and the NixOS rebuild aliases.
- `bash`, and `environment.d` for session-wide environment variables.

### Multiplexers

- `tmux` (submodule): see below.
- `sesh`: tmux session picker.
- `herdr`: terminal workspace config with the herdr-plus quick actions.

### Editors

- `nvim` (submodule): see below.
- `zed`, `micro`.

### Files and media

- `yazi`: file manager with plugins for archives (ouch), mounts, diffs, bookmarks, VCS files, media info, sudo and the Wayland clipboard.
- `nautilus`: user dirs, actions-for-nautilus menu entries, and a Python extension that applies matugen icons and colors live and keeps Nautilus resident.
- `templates`: files for Nautilus's "New Document" menu (C, Python, text, docx, pptx, xlsx).
- `zathura` (PDF), `mpv` (with a single-instance script), `cava` (audio visualizer).
- `spicetify` (Spotify themes and extensions), `fum` (MPRIS player TUI).
- `television`: fuzzy finder with a files channel.

### System tools

- `btop`, `fastfetch` (custom logo), `gitfetch`.
- `better-control`: settings panel for Wi-Fi, Bluetooth, audio and power.
- `gpu-screen-recorder`: recorder UI config, run as a user service.
- `podman` registries, `conda`, and `ollama` as a user service.
- `opencode`: AI coding agent config with a matugen theme.
- `zen-browser`: `prefs.js` for the Zen profile. Copy it into your profile folder.

### Scripts and wrappers

`scripts` goes to `~/scripts`, with `set-proxy`, `set-vpn` and `update-all` linked into `~/.local/bin` so they're on `PATH`:

- `battery.sh`, `battery_watcher.sh`: battery text for hyprlock, and low-battery alerts driven by UPower events.
- `current_player.sh`, `song_detail.sh`: the active MPRIS player, song details and cached cover art for bars and lock screens.
- `set_proxy.sh`: reads GNOME's proxy settings and exports them to the shell.
- `set_vpn.sh`: switches the default route between an openvpn3 tunnel and the normal interface.
- `system_resume.sh`: keeps Wi-Fi, Bluetooth, mute and volume the same across suspend, logout and reboot.
- `update_all.sh`: updates pacman/AUR packages, Flatpaks and LazyVim plugins in one go.

`apps` adds wrappers in `~/.local/bin` for Chrome, Edge and VLC (and `noctalia` adds one for `noctalia-shell`) that start whichever install exists (native, `-stable` or Flatpak), so the same desktop entries work on Arch and NixOS.

## Submodules

- [nvim](https://github.com/ErfanRasti/nvim): LazyVim with matugen-aware tokyonight, local AI chat through Ollama, multicursor, Jupyter notebooks and tmux navigation.
- [tmux](https://github.com/ErfanRasti/tmux): catppuccin status bar in matugen colors, vim keys, sessionx, floating panes and fzf menus.
- [wallpapers](https://github.com/ErfanRasti/wallpapers): pixel-art wallpapers.

Clone with `--recurse-submodules`, or run `git submodule update --init --recursive` afterwards.

## Pre-commit hooks

Run `pre-commit install` once. The hooks:

- swap your home path, username and hostname for `~`, `user` and `host` in committed files, and strip device pairing IDs,
- keep `hardware-configuration.nix.example` in sync with the real file,
- keep the matugen and noctalia template configs in sync.

## License

See [LICENSE](LICENSE).
