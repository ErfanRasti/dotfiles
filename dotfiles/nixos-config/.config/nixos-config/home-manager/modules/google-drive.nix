# Google Drive mounted at ~/GoogleDrive with rclone.
{ pkgs, lib, ... }:
let
  rclone = lib.getExe pkgs.rclone;

  # gdrive-refresh [--docs] [dir]: brings ~/GoogleDrive/<dir> (default: the current
  # folder) up to date with Drive. It exports the Google Docs/Sheets/Slides (size -1 on
  # Drive) in it and its subfolders as real files into the union's local side, removes
  # exports of deleted ones, and makes the mount re-read the paths that changed.
  # Unchanged docs are not downloaded again. Without --docs it also re-lists the folder
  # itself from Drive, for files the mount's change polling hasn't seen yet (only that
  # folder: re-listing all of them one by one took 3 min).
  gdriveRefresh = pkgs.writeShellScriptBin "gdrive-refresh" ''
    set -o pipefail
    rclone=${rclone} sed=${pkgs.gnused}/bin/sed sock=$XDG_RUNTIME_DIR/rclone-gdrive.sock
    m=$HOME/GoogleDrive
    [[ $1 == --docs ]] && { docs=1; shift; }
    d=$(realpath -- "''${1:-.}") || exit
    [[ $d/ == "$m"/* ]] || { echo "gdrive-refresh: $d is not in $m" >&2; exit 1; }
    r=''${d#"$m"} r=''${r#/}
    list=$($rclone lsf -R --files-only --fast-list --format sp --separator $'\t' "Google Drive:$r" | $sed -n 's/^-1\t//p') || exit
    mapfile -t changed < <(printf '%s\n' "$list" | $rclone sync "Google Drive:$r" "''${XDG_CACHE_HOME:-$HOME/.cache}/rclone/gdocs/$r" --files-from - --delete-excluded -v 2>&1 | $sed -n 's/^.*INFO  *: \(.*\): \(Copied\|Deleted\).*/\1/p')
    for i in "''${!changed[@]}"; do changed[i]=file$i=''${r:+$r/}''${changed[i]}; done
    ((''${#changed[@]})) && $rclone rc --unix-socket "$sock" vfs/forget "''${changed[@]}" >/dev/null
    [[ $docs ]] || $rclone rc --unix-socket "$sock" vfs/refresh ''${r:+"dir=$r"} >/dev/null # the root takes no dir
  '';
in
{
  home.packages = [ gdriveRefresh ];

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
  # Nautilus, a file in any app), it runs gdrive-refresh --docs on the whole mount,
  # then waits 1 min before it listens again.
  systemd.user.services.rclone-gdrive-export = {
    Unit = {
      Description = "Export Google Docs for ~/GoogleDrive when it is opened";
      BindsTo = [ "rclone-gdrive.service" ];
      After = [ "rclone-gdrive.service" ];
    };
    Service.ExecStart = "${pkgs.writeShellScript "gdocs-export" ''
      while ${pkgs.inotify-tools}/bin/inotifywait -rqq -e open ~/GoogleDrive; do
        ${lib.getExe gdriveRefresh} --docs ~/GoogleDrive
        sleep 60
      done
    ''}";
    Install.WantedBy = [ "rclone-gdrive.service" ];
  };
}
