--!nonstrict
-- Runs watch.py once for all bars (the AirPods take one connection) and shares
-- what it prints as the "bluetooth" state.
--
-- Part of the dotfiles, under the repo's GPL-3.0 license (LICENSE at the repo root).

local EXITED = "exited" -- runStream has no exit hook, so the shell prints this
-- -S: skip site-packages, which it doesn't use; -B: leave no __pycache__ in the dotfiles
local COMMAND = string.format("python3 -SB '%s/watch.py' '%s/case.json'; echo %s",
  noctalia.pluginDir(), noctalia.pluginDataDir(), EXITED)

local running = false

-- Starts it, and again within 10 s of it exiting.
function update()
  if running then
    return
  end
  running = noctalia.runStream(COMMAND, function(line)
    running = line ~= EXITED
    noctalia.state.set("bluetooth", running and noctalia.json.decode(line))
  end)
end

noctalia.setUpdateInterval(10000)
update()
