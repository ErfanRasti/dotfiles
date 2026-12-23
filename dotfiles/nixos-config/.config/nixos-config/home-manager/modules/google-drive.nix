# Google Drive mounted at ~/GoogleDrive with rclone.
# The "Google Drive" remote, with its own client_id and client_secret (rclone's shared
# one is heavily rate limited from April 2027), lives in ~/.config/rclone/rclone.conf
# and not here: it is secret, and Nix files end up public and in the world-readable store.
#
# Setting up your own client ID (once; rclone docs:
# https://rclone.org/drive/#making-your-own-client-id):
#  1. At https://console.cloud.google.com create a project, then under APIs & Services ->
#     Library enable "Google Drive API".
#  2. Google Auth Platform -> Branding: app name, user support email and developer
#     contact email. Leave the logo empty (a logo needs Google's review). Fill in an
#     application home page and a privacy policy link: Publish stays greyed out without
#     them. A short page of your own that says the app is for personal use and collects
#     no data is enough; it can have any name and needs no link from the rest of a site.
#  3. Data access -> Add or remove scopes -> Manually add scopes:
#     https://www.googleapis.com/auth/drive (a name to paste, not a page to open).
#  4. Audience: User type External (the only choice for a personal Gmail account).
#     Click Publish app -> Confirm, so the status reads "In production". In Testing only
#     the listed test users can sign in and every sign-in expires after 7 days.
#     "Available to any user with a Google Account" is harmless: signing in needs your
#     client ID and secret, and only reaches the Drive of whoever signs in.
#  5. Clients -> Create client -> Desktop app, and copy its client ID and secret.
#  6. On each computer (the same ID and secret work on all of them):
#       systemctl --user stop rclone-gdrive   # the mount would overwrite the new token
#       rclone config
#     Pick e (edit "Google Drive"; n with storage "drive" the first time), paste the ID
#     and secret at the prompts (this keeps them out of shell history), press Enter for
#     the rest, then: advanced config n, refresh token y, web browser y. Google shows
#     "Google hasn't verified this app": Advanced -> Go to ... (unsafe) -> Continue, as
#     it is your own app. Then Shared Drive n, keep y, q, and:
#       systemctl --user start rclone-gdrive
#  7. Check: rclone lsd "Google Drive:" no longer prints the shared client_id NOTICE.
# If the mount later fails to start (access removed, secret reset), sign in again with
# rclone config reconnect "Google Drive": and systemctl --user restart rclone-gdrive.
{ pkgs, lib, ... }:
let
  rclone = lib.getExe pkgs.rclone;

  # gdrive-pull [--docs] [dir]: brings ~/GoogleDrive/<dir> (default: the current
  # folder) up to date with Drive. It exports the Google Docs/Sheets/Slides (size -1 on
  # Drive) in it and its subfolders as real files into the union's local side, removes
  # exports of deleted ones, and makes the mount re-read the paths that changed.
  # Unchanged docs are not downloaded again. Without --docs it also re-lists the folder
  # itself from Drive, for files the mount's change polling hasn't seen yet (only that
  # folder: re-listing all of them one by one took 3 min). --docs skips the subfolders,
  # so opening a folder costs one small Drive listing instead of the whole Drive.
  # Start of both scripts: -h/--help prints help, $d is the folder (default: the current
  # one), $r its path in the mount, $rc talks to the mount.
  inMount = name: help: ''
    [[ $1 == -h || $1 == --help ]] && { cat <<'EOF'
    ${help}EOF
      exit
    }
    set -o pipefail
    rc="${rclone} rc --unix-socket $XDG_RUNTIME_DIR/rclone-gdrive.sock"
    m=$HOME/GoogleDrive
    d=$(realpath -- "''${1:-.}") || exit
    [[ $d/ == "$m"/* ]] || { echo "${name}: $d is not in $m" >&2; exit 1; }
    r=''${d#"$m"} r=''${r#/}
  '';

  gdrivePull = pkgs.writeShellScriptBin "gdrive-pull" ''
    [[ $1 == --docs ]] && { docs=1; shift; }
    ${inMount "gdrive-pull" ''
      Usage: gdrive-pull [--docs] [folder]

      Brings a folder of ~/GoogleDrive up to date with Google Drive (the website).
      folder is the one you are in unless you name one.

      What it does:
        - Lists the folder again from Drive, so files added or changed on the
          website show up now instead of at the mount's next check (about once
          a minute). Only that folder is listed again, not its subfolders.
        - Downloads the Google Docs, Sheets and Slides in it and its subfolders
          as .docx, .xlsx and .pptx files, so apps can open them. Only the
          changed ones are downloaded, and copies of deleted ones are removed.

        --docs     only download the Docs, Sheets and Slides of the folder
                   itself, not its subfolders (this already runs by itself when
                   you open a folder or a file in ~/GoogleDrive)
        -h, --help show this help

      Good to know:
        - It never changes anything on Drive.
        - The downloaded Docs are read-only copies. Saving over one puts a new,
          separate file on Drive next to the Google one, so edit the original
          on the website instead.
    ''}
    c=''${XDG_CACHE_HOME:-$HOME/.cache}/rclone/gdocs/$r
    # With --docs, sync --delete-excluded would also delete the exports in the
    # subfolders it doesn't list, so it copies and drops this folder's stale ones below.
    if [[ $docs ]]; then depth=(--max-depth 1) up=copy; else depth=() up=(sync --delete-excluded); fi
    list=$(${rclone} lsf -R "''${depth[@]}" --files-only --fast-list --format sp --separator $'\t' "Google Drive:$r" | ${pkgs.gnused}/bin/sed -n 's/^-1\t//p') || exit
    mapfile -t changed < <(printf '%s\n' "$list" | ${rclone} "''${up[@]}" "Google Drive:$r" "$c" --files-from - -v 2>&1 | ${pkgs.gnused}/bin/sed -n 's/^.*INFO  *: \(.*\): \(Copied\|Deleted\).*/\1/p')
    if [[ $docs && -d $c ]]; then
      mapfile -t stale < <(${pkgs.findutils}/bin/find "$c" -maxdepth 1 -type f -printf '%P\n' | ${pkgs.gnugrep}/bin/grep -vxF -f <(printf '%s\n' "$list"))
      ((''${#stale[@]})) && rm -- "''${stale[@]/#/$c/}" && changed+=("''${stale[@]}")
    fi
    for i in "''${!changed[@]}"; do changed[i]=file$i=''${r:+$r/}''${changed[i]}; done
    ((''${#changed[@]})) && $rc vfs/forget "''${changed[@]}" >/dev/null
    [[ $docs ]] || $rc vfs/refresh ''${r:+"dir=$r"} >/dev/null # the root takes no dir
  '';

  # gdrive-push [dir]: sends the saves under ~/GoogleDrive/<dir> (default: the current
  # folder) to Drive now and waits until Drive has them. The mount uploads saves on its
  # own, but only 5 s after the last write, and after a failed try it waits before the
  # next one. Stops with an error if an upload fails (the mount keeps retrying it).
  gdrivePush = pkgs.writeShellScriptBin "gdrive-push" ''
    ${inMount "gdrive-push" ''
      Usage: gdrive-push [folder]

      Sends the files you saved in a folder of ~/GoogleDrive (and its subfolders)
      to Google Drive (the website) now, and waits until Drive has all of them.
      folder is the one you are in unless you name one.

      You don't need it for files to upload: the mount sends every save by
      itself about 5 seconds after the last write. Use it when you want to be
      sure Drive has your files, e.g. before you shut down, go offline or open
      them on another device.

        -h, --help show this help

      Good to know:
        - It prints nothing and exits 0 once everything is uploaded.
        - It never deletes or downloads anything. Deletes, renames and new
          folders reach Drive right away and don't need it.
        - If an upload fails (offline, or Drive refused it) it stops with an
          error. The file is not lost: the mount keeps it and retries, so run
          gdrive-push again later.
    ''}
    # One line per queued file under the folder: id, tries, uploading.
    while q=$($rc vfs/queue | ${lib.getExe pkgs.jq} -r --arg r "''${r:+$r/}" '.queue[] | select(.name | startswith($r)) | "\(.id) \(.tries) \(.uploading)"') || exit; [[ $q ]]; do
      while read -r id tries up; do
        [[ $up == true ]] && continue
        ((tries)) && { echo "gdrive-push: an upload failed, the mount will retry it" >&2; exit 1; }
        $rc vfs/queue-set-expiry id="$id" expiry=-1e9 >/dev/null
      done <<<"$q"
      sleep 1
    done
  '';
in
{
  home.packages = [
    gdrivePull
    gdrivePush
  ];

  # Google Drive mount as a user service instead of an activation step: it mounts at
  # every login (not only after a switch), retries while offline, and unmounts on logout.
  # Google Docs/Sheets/Slides have no size on Drive (rclone exports them on read), so a
  # plain mount shows them as 0 bytes and often reads them as empty. The mount is a union
  # instead: Drive without them, plus their exports from rclone-gdrive-export (read-only;
  # saving over one writes a regular file to Drive next to the Google one).
  systemd.user.services.rclone-gdrive = {
    Unit = {
      Description = "Mount Google Drive at ~/GoogleDrive with rclone";
      # Keep retrying (every RestartSec) until the network lets it through, e.g. past a
      # captive portal at login, instead of giving up after a few quick failures.
      StartLimitIntervalSec = 0;
    };
    Service = {
      Type = "notify";
      Environment = [
        "PATH=/run/wrappers/bin" # setuid fusermount3
        "RCLONE_CONFIG_DRIVE_TYPE=alias" # union upstreams are split on spaces
        "'RCLONE_CONFIG_DRIVE_REMOTE=Google Drive:'"
        "RCLONE_CONFIG_GDRIVE_TYPE=union"
        "'RCLONE_CONFIG_GDRIVE_UPSTREAMS=drive: %C/rclone/gdocs:ro'"
        "RCLONE_CONFIG_GDRIVE_CREATE_POLICY=ff" # new files go to Drive
      ];
      ExecStartPre = [
        "-/run/wrappers/bin/fusermount3 -uz %h/GoogleDrive" # stale mount first: mkdir can't stat it
        # A failed start leaves the rc socket behind, and rclone won't bind over it.
        "${pkgs.coreutils}/bin/rm -f %t/rclone-gdrive.sock"
        "${pkgs.coreutils}/bin/mkdir -p %h/GoogleDrive %C/rclone/gdocs"
      ];
      # A folder is listed from Drive only when it is first opened, then kept (change
      # polling refreshes it); file reads (Nautilus sniffs and thumbnails it as local)
      # are cached on disk.
      # Offline, Nautilus froze on this mount: every statfs (free space) asked Drive, and
      # an uncached read waited out a 1 min connect timeout on each of its 10 tries.
      # Without About, statfs stays local; a 5 s connect timeout fails the rest fast.
      # Keep the 10 tries: rclone backs off with them when Drive rate-limits the mount.
      # The rc socket (in the private runtime dir) lets the export drop stale entries.
      ExecStart = "${rclone} mount gdrive: %h/GoogleDrive --dir-cache-time 1000h --vfs-cache-mode full --vfs-cache-max-size 10G --vfs-cache-max-age 720h --disable About --contimeout 5s --drive-skip-gdocs --rc --rc-addr unix://%t/rclone-gdrive.sock --rc-no-auth";
      Restart = "on-failure";
      RestartSec = 30;
    };
    Install.WantedBy = [ "default.target" ];
  };

  # Runs only while ~/GoogleDrive is in use: when a folder in it is opened (in Nautilus,
  # or a file of it in any app), it runs gdrive-pull --docs on that folder only, in the
  # background and at most once a minute per folder. It watches only ~/GoogleDrive and
  # the folders opened since it started: inotifywait -r would walk the whole tree and
  # make the mount list every folder from Drive.
  systemd.user.services.rclone-gdrive-export = {
    Unit = {
      Description = "Export Google Docs for ~/GoogleDrive when it is opened";
      BindsTo = [ "rclone-gdrive.service" ];
      After = [ "rclone-gdrive.service" ];
    };
    Service.ExecStart = "${pkgs.writeShellScript "gdocs-export" ''
      declare -A seen=([$HOME/GoogleDrive]=0) # watched folder -> time of its last export
      while :; do
        for d in "''${!seen[@]}"; do [[ -d $d ]] || unset -v 'seen[$d]'; done # deleted ones
        # The event and the opened path: a folder, or a file whose folder is exported.
        e=$(${pkgs.inotify-tools}/bin/inotifywait -q -e open --format '%e %w%f' -- "''${!seen[@]}") || { sleep 5; continue; }
        p=''${e#* } p=''${p%/}
        [[ ''${e%% *} == *ISDIR* ]] && d=$p || d=''${p%/*}
        t=''${seen[$d]:-0}
        ((EPOCHSECONDS - t < 60)) && continue
        seen[$d]=$EPOCHSECONDS
        ${lib.getExe gdrivePull} --docs "$d" & # keeps listening while Drive answers
      done
    ''}";
    Install.WantedBy = [ "rclone-gdrive.service" ];
  };
}
