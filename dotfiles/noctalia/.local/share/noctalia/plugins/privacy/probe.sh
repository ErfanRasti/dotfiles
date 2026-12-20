#!/usr/bin/env bash
# One snapshot of what is using the screen, camera, microphone, system audio and
# location, as one JSON line: {"screen":[apps],"camera":[apps],"mic":[apps],
# "audio":[apps],"location":[apps],"tabs":{"mic":{app:tab},...}}.
# Polled by widget.luau.
#
#   mic      : running capture streams (Stream/Input/Audio) from an input, minus
#              plumbing: virtual loopbacks (the meet mic's share_in/meet_mic_in),
#              pavucontrol's peak meters, noctalia's and cava's visualizers
#   audio    : the same, recording an output instead (what the speakers play):
#              stream.capture.sink or a *.monitor target. Uses the mic's filter
#   camera   : running video consumers linked to a v4l2/libcamera source, a running
#              camera source nobody claims, and apps holding /dev/video* directly
#              (bypassing PipeWire)
#   screen   : running video consumers linked to a screencast (a non-camera
#              Video/Source or a portal's Stream/Output/Video), or such a source
#              running on its own
#   location : apps GeoClue is locating for (browsers, the location portal), named
#              from GeoClue's debug log; see below
#   tabs     : per kind, the browser tab each app shows, from its window title in
#              umbriel (focused window first), cut to its shortest part, mostly the
#              site ("Some video - YouTube - Google Chrome" -> "YouTube"). A stream's
#              window is the browser window of its process or the nearest parent
#              (Chrome captures in a child process); a locating app's is found by its
#              app_id. Worked out only while something is in use. A window shows its
#              active tab, so this is the right tab when the page asked from the
#              foreground, as they mostly do (the permission prompt needs it there).
#
# $1 $2 $3: noctalia's own shell.privacy.{mic,cam,screen}_filter_regex (app names
# matching them are ignored, as by the built-in privacy widget); empty = none.
#
# Part of the dotfiles, under the repo's GPL-3.0 license (LICENSE at the repo root).

# Apps opening the camera device themselves, one per line; PipeWire/WirePlumber
# holding it is what the PipeWire graph already reports.
direct=
while read -r fd; do
  read -r comm < "${fd%/fd}/comm" || continue
  case $comm in pipewire | wireplumber | .pipewire-* | .wireplumber-*) ;; *) direct+=$comm$'\n' ;; esac
done < <(find /proc/[0-9]*/fd -maxdepth 1 -lname '/dev/video*' -printf '%h\n' 2>/dev/null)

# Apps GeoClue is locating for, one per line. GeoClue hides a client's DesktopId
# (and whether it's active) from everyone but the app holding it, so the names come
# from its debug log (G_MESSAGES_DEBUG, host/modules/location.nix): "'zen'
# started." / "'zen' stopped." in the current geoclue run, read only while the
# Manager's public InUse is true (some client is actually locating). A bare client
# object doesn't count: Zen keeps an idle one after a site asks, even when the
# agent refused it (Location off). An active client the log doesn't name still
# counts, as "Location". Timezone
# daemons are system plumbing, not shown (as on a Mac).
# Only asks a running geoclue: busctl's --auto-start=no isn't honoured, and polling
# would restart geoclue every time it idles out after 60 s.
GC=org.freedesktop.GeoClue2
location=
if [[ $(busctl --system call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus \
  NameHasOwner s $GC 2>/dev/null) == "b true" ]] &&
  [[ $(busctl --system get-property $GC /org/freedesktop/GeoClue2/Manager $GC.Manager InUse 2>/dev/null) == "b true" ]]; then
  ids=$(journalctl _SYSTEMD_UNIT=geoclue.service _PID="$(systemctl show -p MainPID --value geoclue.service)" \
    -o cat --no-pager 2>/dev/null | awk -v q="'" '
      $NF == "started." || $NF == "stopped." {
        if (substr($0, 1, 1) != q) next
        seen = 1; id = substr($0, 2, length($0) - length($NF) - 3); on[id] = ($NF == "started.")
      }
      END {
        if (!seen) print "Location"
        for (id in on) if (on[id] && id !~ /^(automatic-timezoned|localtimed|gnome-datetime-panel)$/) print id
      }')
  # A DesktopId's app name from its .desktop file ("zen" -> "Zen Browser"), else the id;
  # each line "name<TAB>app_id regex" (the DesktopId is the browser's Wayland app_id).
  while read -r id; do
    [[ -n $id ]] || continue
    name=$id
    for d in "${XDG_DATA_HOME:-$HOME/.local/share}" ${XDG_DATA_DIRS//:/ }; do
      [[ -r $d/applications/$id.desktop ]] || continue
      while IFS= read -r l; do [[ $l == Name=* ]] && { name=${l#Name=}; break; }; done < "$d/applications/$id.desktop"
      break
    done
    re=
    [[ $id == Location ]] || re="^${id//./\\.}\$"
    location+=$name$'\t'$re$'\n'
  done <<< "$ids"
fi

# Chromium-based browsers locate without GeoClue; root notes which one last scanned
# Wi-Fi to do it, as "<epoch> <name>" (host/modules/location.nix). Shown 15 s.
if { read -r t b < /run/browser-location/active; } 2>/dev/null && (( EPOCHSECONDS - t < 15 )); then
  case $b in
    "Google Chrome") re=^google-chrome ;;
    Chromium) re=^chromium ;;
    "Microsoft Edge") re=^microsoft-edge ;;
    *) re= ;;
  esac
  location+=$b$'\t'$re$'\n'
fi

# Stage 1: the apps per kind, with each stream's process id (from its PipeWire
# client) under "pids" while anything is in use.
out=$(pw-dump 2>/dev/null | jq -c \
  --arg micRe "${1:-}" --arg camRe "${2:-}" --arg screenRe "${3:-}" \
  --arg direct "$direct" --arg location "$location" '
  def lines: split("\n") | map(select(. != ""));
  def truthy: tostring == "true";
  def app: .p["application.name"] // .p["application.process.binary"]
           // .p["node.description"] // .p["node.name"] // "?";
  def cls: .p["media.class"] // "";
  def running: .state == "running";
  def isCamera: cls == "Video/Source" and ((.p["device.api"] // "") | test("^(v4l2|libcamera)$"));
  def isScreen: (cls == "Video/Source" and (isCamera | not)) or cls == "Stream/Output/Video";

  ([.[] | select(.type == "PipeWire:Interface:Client")
        | {key: (.id | tostring), value: (.info.props["application.process.id"] // null)}]
   | from_entries) as $clients
  | ([.[] | select(.type == "PipeWire:Interface:Node")
        | {id, state: .info.state, p: (.info.props // {})}]
     | map(.pid = $clients[(.p["client.id"] // "" | tostring)])) as $nodes
  | ([.[] | select(.type == "PipeWire:Interface:Link")
          | {o: .info["output-node-id"], i: .info["input-node-id"]}]) as $links
  | ([$nodes[] | select(isCamera) | .id]) as $cams
  | ([$nodes[] | select(isScreen) | .id]) as $screens
  | ([$nodes[] | select(cls == "Stream/Input/Video" and running)
       | . as $c | {app: app, pid, from: [$links[] | select(.i == $c.id) | .o]}]) as $viewers
  | def kind($re): (if $re == "" then . else map(select(.app | test($re) | not)) end)
      | {apps: (map(.app) | unique),
         pids: (map(select(.pid != null) | {key: .app, value: (.pid | tostring)}) | from_entries)};
    ([$viewers[] | select(any(.from[]; IN($screens[])))]
     + [$nodes[] | select(isScreen and running) | . as $s
                 | select(any($links[]; .o == $s.id) | not) | {app: app, pid}]
     | kind($screenRe)) as $screen
  | ([$viewers[] | select(any(.from[]; IN($cams[])))] as $v
     | ($v
        + (if $v == [] and any($nodes[]; isCamera and running) then [{app: "Camera"}] else [] end)
        + ($direct | lines | map({app: .})))
     | kind($camRe)) as $camera
  # Real audio captures, split by whether they record an output (true) or an input.
  | ([$nodes[] | select(cls == "Stream/Input/Audio" and running
          and (.p["node.virtual"] | truthy | not)
          and ((.p["media.name"] // "") != "Peak detect")
          and ([app, .p["node.name"] // ""] | any(test("noctalia|^cava$"; "i")) | not))
      | {app: app, pid,
         out: ((.p["stream.capture.sink"] | truthy)
               or ((.p["target.object"] // "" | tostring) | endswith(".monitor")))}]
     | group_by(.out)) as $captures
  | ([$captures[] | select(.[0].out | not)[]] | kind($micRe)) as $mic
  | ([$captures[] | select(.[0].out)[]] | kind($micRe)) as $audio
  | {screen: $screen.apps, camera: $camera.apps, mic: $mic.apps, audio: $audio.apps,
     location: ($location | lines | map(split("\t")[0]) | unique),
     pids: {screen: $screen.pids, camera: $camera.pids, mic: $mic.pids, audio: $audio.pids}}
  | if [.screen, .camera, .mic, .audio, .location] | add == [] then del(.pids) end')

# Stage 2, only while something is in use: each app's tab, from umbriel's windows
# and the process tree (pid -> parent pid).
if [[ $out == *'"pids"'* ]] &&
  wins=$(umbriel windows --json 2>/dev/null) && [[ $wins == \[* ]]; then
  ps -eo pid=,ppid= | awk 'BEGIN { printf "{" } { printf "%s\"%s\":\"%s\"", (NR > 1 ? "," : ""), $1, $2 } END { print "}" }' |
    jq -c --argjson wins "$wins" --arg location "$location" --argjson out "$out" '
    . as $parent
    # Browser windows, focused first, as their tab: the title minus the trailing
    # " - Google Chrome" / " — Zen Browser" / " - Profile - Microsoft Edge" and a
    # leading "(3) " unread count, cut at " - ", " | " ... to its shortest part (the
    # later one on a tie: the site name mostly comes last).
    | def tab: sort_by([(.active | not), ((.focused and .visible) | not), (.visible | not), (.focused | not)])
        | first // empty
        | .title // ""
        | sub("\\s+[-–—]\\s+[^-–—]*(Chrome|Chromium|Firefox|Zen|Edge|Brave|Vivaldi|Browser)[^-–—]*$"; "")
        | sub("^\\(\\d+\\)\\s*"; "")
        | [splits("\\s+[-–—|·:]\\s+") | select(. != "")] | reverse | min_by(length) // empty;
      [$wins[] | select((.app_id // "") | test("chrom|firefox|zen|edge|brave|vivaldi|librewolf|floorp"; "i"))
       | .pid |= tostring] as $browsers
    # The pid and its parents up to init, then the browser windows of the nearest.
    | def tabOf($pid): [$pid | recurse($parent[.] // empty; . != "0" and . != "1")] as $chain
        | first($chain[] as $p | [$browsers[] | select(.pid == $p)] | select(length > 0)) // [] | tab;
      $out | del(.pids) | .tabs = (
        ($out.pids | map_values(map_values(tabOf(.)))) + {location: (
          $location | split("\n") | map(select(. != "") | split("\t") | select(length > 1 and .[1] != ""))
          | map(.[1] as $re | {key: .[0], value: ([$wins[] | select((.app_id // "") | test($re; "i"))] | tab)})
          | from_entries)})'
else
  echo "$out"
fi
