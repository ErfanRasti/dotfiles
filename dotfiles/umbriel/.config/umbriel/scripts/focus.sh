#!/usr/bin/env bash
# Mod+H/J/K/L (and the arrows): directional focus that also understands tabs and scratchpads.
#   shown scratchpad window -> nearest other scratchpad window in that direction (by centre)
#   stacking workspace      -> up/down: previous/next workspace; left/right: previous/next window
#   tab group (left/right)  -> previous/next tab, then on to the neighbouring column
#   otherwise               -> the usual focus (left/right: or output; up/down: or workspace)
# Usage: focus.sh <left|right|up|down>

dir="$1"
# jq prints the umbriel action to run; empty means do nothing.
read -r -a act < <(umbriel windows --json | jq -r --arg d "$dir" \
  --slurpfile ws <(umbriel workspaces --json) '
  (map(select(.focused or (.active and .scratchpad != "" and .visible))) | first) as $f
  | (if $d == "left" or $d == "right" then "window-focus-or-output-\($d)"
     else "window-focus-or-workspace-\($d)" end) as $fallback
  | if ($f.scratchpad // "") != "" then
      # scratchpad: candidates strictly in the direction; nearest by distance (off-axis x2)
      [ .[] | select(.scratchpad != "" and .visible and .id != $f.id)
        | {id, dx: ((.x + .w/2) - ($f.x + $f.w/2)), dy: ((.y + .h/2) - ($f.y + $f.h/2))}
        | select(if $d == "left" then .dx < 0 elif $d == "right" then .dx > 0
                 elif $d == "up" then .dy < 0 else .dy > 0 end)
        | .cost = (if $d == "left" or $d == "right" then (.dx|fabs) + 2*(.dy|fabs)
                   else (.dy|fabs) + 2*(.dx|fabs) end) ]
      | (sort_by(.cost) | first) as $t
      | if $t then "window-focus \($t.id)" else "" end
    elif any($ws[0][]; .focused and .layout == "stacking") then
      {left: "window-focus-previous", right: "window-focus-next",
       up: "workspace-previous", down: "workspace-next"}[$d]
    elif $f == null then $fallback
    elif $f.tabbed and ($d == "left" or $d == "right") then
      ([ .[] | select(.workspace == $f.workspace and .column == $f.column and .tabbed) ] | length) as $n
      | if $d == "left" and $f.tab_index > 0 then "column-focus-tab-previous"
        elif $d == "right" and $f.tab_index < $n - 1 then "column-focus-tab-next"
        else $fallback end
    else $fallback end')
[[ -z "${act[*]}" ]] || exec umbriel msg "${act[@]}"
