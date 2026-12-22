# Google Drive mounted at ~/GoogleDrive with rclone.
{ pkgs, lib, ... }:
let
  rclone = lib.getExe pkgs.rclone;

  # gdrive-pull [--docs] [dir]: brings ~/GoogleDrive/<dir> (default: the current
  # folder) up to date with Drive. It exports the Google Docs/Sheets/Slides (size -1 on
  # Drive) in it and its subfolders as real files into the union's local side, removes
  # exports of deleted ones, and makes the mount re-read the paths that changed.
  # Unchanged docs are not downloaded again. Without --docs it also re-lists the folder
  # itself from Drive, for files the mount's change polling hasn't seen yet (only that
  # folder: re-listing all of them one by one took 3 min).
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

        --docs     only download the Docs, Sheets and Slides (this already runs
                   by itself when you open something in ~/GoogleDrive)
        -h, --help show this help

      Good to know:
        - It never changes anything on Drive.
        - The downloaded Docs are read-only copies. Saving over one puts a new,
          separate file on Drive next to the Google one, so edit the original
          on the website instead.
    ''}
    list=$(${rclone} lsf -R --files-only --fast-list --format sp --separator $'\t' "Google Drive:$r" | ${pkgs.gnused}/bin/sed -n 's/^-1\t//p') || exit
    mapfile -t changed < <(printf '%s\n' "$list" | ${rclone} sync "Google Drive:$r" "''${XDG_CACHE_HOME:-$HOME/.cache}/rclone/gdocs/$r" --files-from - --delete-excluded -v 2>&1 | ${pkgs.gnused}/bin/sed -n 's/^.*INFO  *: \(.*\): \(Copied\|Deleted\).*/\1/p')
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
      # Whole tree listed once at mount and kept (change polling refreshes it); file
      # reads (Nautilus sniffs and thumbnails it as local) are cached on disk.
      # Offline, Nautilus froze on this mount: every statfs (free space) asked Drive, and
      # an uncached read waited out a 1 min connect timeout on each of its 10 tries.
      # Without About, statfs stays local; a 5 s connect timeout fails the rest fast.
      # Keep the 10 tries: rclone backs off with them when Drive rate-limits the mount.
      # The rc socket (in the private runtime dir) lets the export drop stale entries.
      ExecStart = "${rclone} mount gdrive: %h/GoogleDrive --dir-cache-time 1000h --vfs-refresh --vfs-cache-mode full --vfs-cache-max-size 10G --vfs-cache-max-age 720h --disable About --contimeout 5s --drive-skip-gdocs --rc --rc-addr unix://%t/rclone-gdrive.sock --rc-no-auth";
      Restart = "on-failure";
      RestartSec = 30;
    };
    Install.WantedBy = [ "default.target" ];
  };

  # Runs only while ~/GoogleDrive is in use: when anything in it is opened (a folder in
  # Nautilus, a file in any app), it runs gdrive-pull --docs on the whole mount,
  # then waits 1 min before it listens again.
  systemd.user.services.rclone-gdrive-export = {
    Unit = {
      Description = "Export Google Docs for ~/GoogleDrive when it is opened";
      BindsTo = [ "rclone-gdrive.service" ];
      After = [ "rclone-gdrive.service" ];
    };
    Service.ExecStart = "${pkgs.writeShellScript "gdocs-export" ''
      while ${pkgs.inotify-tools}/bin/inotifywait -rqq -e open ~/GoogleDrive; do
        ${lib.getExe gdrivePull} --docs ~/GoogleDrive
        sleep 60
      done
    ''}";
    Install.WantedBy = [ "rclone-gdrive.service" ];
  };
}
