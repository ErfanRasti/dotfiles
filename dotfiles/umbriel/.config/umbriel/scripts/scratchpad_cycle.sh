#!/usr/bin/env bash
# Mod+Tab / Mod+Shift+Tab: next / previous window.
#
# Usage: scratchpad_cycle.sh [next|prev]
#   shown scratchpad   -> its windows, left to right, wrapping; all stay visible
#   stacking workspace -> the next / previous window in layout order
#   otherwise          -> switch between floating and tiled windows

exec >/dev/null 2>&1 # nothing below prints anything useful; $(...) still captures jq
step=1; [[ "$1" == prev ]] && step=-1

# Shown scratchpad windows sorted by position; from the active one (none: before the first
# or after the last) step once. jq's negative index counts from the end, so -1 wraps.
id="$(umbriel windows --json | jq -r --argjson s "$step" '
  [ .[] | select(.scratchpad != "" and .visible) ] | sort_by(.x, .y)
  | if . == [] then empty
    else ((map(.active) | index(true)) // (if $s > 0 then -1 else 0 end)) as $i
      | .[($i + $s) % length].id end')"
[[ -n "$id" ]] && exec umbriel msg window-focus "$id"

if umbriel workspaces --json | jq -e 'any(.[]; .focused and .layout == "stacking")'; then
  [[ $step == 1 ]] && act=window-focus-next || act=window-focus-previous
else
  act=window-focus-switch-floating
fi
exec umbriel msg "$act"
