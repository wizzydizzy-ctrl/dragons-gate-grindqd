local options = ...
local stance = options.stance
local GrindQD = {}
local session, timer, sending
local handlers = {}
local resumeTimer
local stopWords = { broken=true, worn=true, damaged=true, with=true, of=true }
local savedTrips = options.trips
local trainer = 1647
local interval = 0.10
local settle = 0.18

-- These exits were walked in the Mercenary Guild. Each step must reach its room ID.
local towardTrainer = {
    [1502] = {"north", trainer},
    [1648] = {"west", trainer},
    [1649] = {"west", 1502},
    [1650] = {"west", 1649},
}
local backFromTrainer = {
    [1647] = {"south", 1502},
    [1502] = {"east", 1649},
    [1649] = {"east", 1650},
}

local function game()
    local char = gmcp and gmcp.Char or {}
    local room = gmcp and gmcp.Room and gmcp.Room.Info or {}
    return char.Status and char.Status.name, tonumber(room.num), char.Vitals or {}
end

local function say(message)
    echo("\n[GrindQD] " .. message .. "\n")
end

local function setTrip(name, trip)
    savedTrips[name:lower()] = trip
    if not options.saveTrips(savedTrips) then say("Could not save training progress to this profile.") end
end

local function stop(reason)
    if not session then return end
    session = nil
    if timer then killTimer(timer); timer = nil end
    if reason then say(reason) end
end

local function fail(reason)
    stop(reason .. " Use grindqd start when ready.")
end

local function itemName(label)
    return (label:lower():gsub("^your ", ""):gsub("^an? ", ""):gsub("^some ", "")
        :gsub("^the ", ""):gsub("^glowing ", ""))
end

local function readRoundtime(vitals, now)
    local delay = tonumber(vitals.roundtime)
    if delay and delay >= 0 and delay ~= session.gmcpDelay then
        session.gmcpDelay = delay
        session.gmcpReadyAt = now + delay
    end
end

local function issue(command, kind, value, followup)
    session.pending = {
        command = command, kind = kind, value = value, followup = followup, deadline = getEpoch() + 6,
    }
    sending = true
    send(command)
    if followup and session then send(followup) end
    sending = false
end

local function finish()
    session.pending = nil
    session.readyAt = math.max(session.readyAt, getEpoch() + settle)
end

local function hasWord(name, word)
    return (" " .. name .. " "):find(" " .. word .. " ", 1, true) ~= nil
end

local function selector(item, items)
    local words = {}
    for word in item.name:gmatch("[a-z][a-z'-]+") do words[#words + 1] = word end
    for index = #words, 1, -1 do
        local word = words[index]
        local safe = not stopWords[word]
        for _, other in ipairs(items) do
            if other ~= item then
                for part in other.name:gmatch("[a-z][a-z'-]+") do
                    if part:sub(1, #word) == word then safe = false; break end
                end
            end
            if not safe then break end
        end
        if safe then return word end
    end
end

local function inventoryLine(line, pending)
    if line == "Items equipped:" then
        pending.section = "equipped"
        return
    end
    if line == "Items carried:" then
        pending.section = "carried"
        return
    end
    if not pending.section then return end

    if line:match("^Your inventory totals ") then
        if pending.section ~= "carried" then return end
        session.items = pending.items or {}
        finish()
        return
    end

    local label, position
    if options.game then label, position = options.game.inventoryLabel(line)
    else label, position = line:match("^(.-)%s+%[[%d.]+%s+lbs?%]%s*(.*)$") end
    if not label then return end
    pending.items = pending.items or {}
    pending.items[#pending.items + 1] = {
        name = itemName(label), equipped = pending.section == "equipped", position = position:lower(),
    }
end

local function findItem(word, equipped)
    for _, item in ipairs(session.items or {}) do
        if (equipped == nil or item.equipped == equipped) and hasWord(item.name, word) then return item end
    end
end

local function setup()
    local stored = session.packWeapon
    if stored then return issue("put " .. stored.word .. " in backpack", "pack weapon", stored.name) end
    if not session.items then return issue("inventory", "inventory") end

    local backpack = findItem("backpack", false)
    if not backpack then return fail("A carried backpack is required.") end
    local backpacks = 0
    for _, item in ipairs(session.items) do
        if hasWord(item.name, "backpack") then backpacks = backpacks + 1 end
    end
    if backpacks > 1 then return fail("Keep one accessible backpack while grinding Quickdraw.") end
    if backpack.name:match("^closed ") then return issue("open backpack", "open") end

    local shield
    for _, item in ipairs(session.items) do
        if item.position:match("shield") then shield = item end
        if item.equipped and item.position:match("hand") and not item.position:match("shield")
            and not (hasWord(item.name, "lantern") or hasWord(item.name, "torch") or hasWord(item.name, "lamp")) then
            local word = selector(item, session.items)
            if not word then return fail("Could not safely identify " .. item.name .. " in your hands.") end
            if hasWord(item.name, "rock") then
                return issue("unready " .. word, "setup rock", item.name)
            end
            return issue("remove " .. word, "remove weapon", { name = item.name, word = word })
        end
    end

    local lantern = findItem("lantern", true) or findItem("torch", true) or findItem("lamp", true)
    if session.probeLight and lantern and hasWord(lantern.name, "lantern") and not DGAutoLight then
        return issue("remove lantern", "probe lantern")
    end
    session.probeLight = nil
    if session.light == nil then return issue("look", "light") end
    if not session.light and not lantern then
        if shield then
            local word = selector(shield, session.items)
            if not word then return fail("Could not safely identify the readied shield.") end
            session.shield = { name = shield.name, word = word }
            return issue("remove " .. word, "remove shield", shield.name)
        end
        if not findItem("lantern", false) then return issue("get lantern from backpack", "get lantern") end
        return issue("wear lantern", "light lantern")
    end

    if session.light and not lantern and not shield then
        local candidate
        for _, item in ipairs(session.items) do
            if not item.equipped and not hasWord(item.name, "broken")
                and (hasWord(item.name, "shield") or hasWord(item.name, "buckler")) then
                if candidate then candidate = nil; break end
                candidate = item
            end
        end
        local word = session.shield and session.shield.word or candidate and selector(candidate, session.items)
        if word then return issue("wear " .. word, "wear shield") end
    end
    local rock = findItem("rock", false)
    if not rock then return issue("get rock from backpack", "get rock") end
    for _, item in ipairs(session.items) do
        if item ~= rock and item.name:match("%f[%a]rock") then
            return fail("Keep one practice rock in your inventory.")
        end
    end
    if not session.home then
        local _, room = game()
        if not towardTrainer[room] then return fail("Start in one of the nearby Mercenary Guild practice rooms.") end
        session.room, session.home = room, room
    end
    session.rockName, session.stage = rock.name, "practice"
end

local function recordSkill(uses, rank, now)
    session.uses, session.rank = uses, rank
    session.skillAt = now
    if session.stage == "training" then
        if rank > (session.trip.rank or -1) and uses > 0 then
            session.stage, session.trip.stage = "return", "return"
            setTrip(session.name, session.trip)
            say("Quickdraw raised to " .. rank .. ". Returning to practice.")
        end
    else
        session.ready = session.ready or uses == 0
        if uses >= 5 then session.nearCycles = 0 end
    end
end

local function readHudSkill(now)
    local hud
    if options.game then
        hud = options.game.activeController(session.name)
        if not hud then return end
    else
        hud = DGHUD and DGHUD.controller
        if not hud or not hud.started or not hud.character_entry_started
            or tostring(hud.character_entry_name or ""):lower() ~= session.name:lower() then return end
    end
    local quiet = hud.quiet_refresh
    local at = quiet and quiet.updated and quiet.updated.skill
    local snapshot = hud.collector and hud.collector.snapshot and hud.collector.snapshot.skills
    local clock = os.time()
    local display = hud.settings and hud.settings.display
    local period = tonumber(display and display.auto_refresh_seconds) or 0
    if not snapshot or not snapshot.items or type(at) ~= "number" or at > clock
        or clock - at > math.max(60, 2 * period) or snapshot == session.hudSkills then return end
    -- Record the snapshot even when it's too old so it won't replace a direct check.
    session.hudSkills = snapshot
    if session.directSkillAt and at <= session.directSkillAt then return end
    for _, row in ipairs(snapshot.items) do
        if type(row.name) == "string" and row.name:lower() == "quickdraw" then
            local uses, rank = tonumber(row.remain), tonumber(row.level)
            if uses and rank and uses >= 0 then recordSkill(uses, rank, now) end
            return
        end
    end
end

local function shouldCheckSkill(now)
    -- The HUD's reports normally cover this. Only probe near zero after more practice.
    return session.uses and session.uses > 0 and session.uses < 5
        and session.nearCycles and session.nearCycles >= 2
        and now >= math.max((session.skillAt or 0) + 3, session.nextSkillCheck or 0)
end

local function practice()
    if session.ready and not session.rockReady then
        if not session.rank then return issue("skill", "skill") end
        if not session.trip then
            session.trip = { home = session.home, rank = session.rank, stage = "outbound" }
            setTrip(session.name, session.trip)
        end
        session.stage = "outbound"
        return
    end
    if session.rockReady then return issue("unready rock", "unready rock") end
    local now = getEpoch()
    if shouldCheckSkill(now) then
        session.nextSkillCheck, session.nearCycles = now + 8, 0
        return issue("skill", "skill")
    end
    if session.setupAgain then
        session.stage, session.items, session.setupAgain = "setup", nil, nil
        return
    end
    issue("ready rock", "ready rock")
end

local function travel(room)
    local trip = session.trip
    if session.stage == "outbound" then
        if room == trainer then
            return issue("train raise 8", "train")
        end
        local step = towardTrainer[room]
        if not step then return fail("No verified walk to the Mercenary trainer from room " .. room .. ".") end
        return issue(step[1], "walk", step[2])
    end

    if room == trip.home then
        session.stage, session.items, session.ready = "setup", nil, false
        session.probeLight = true
        session.light, session.nearCycles = nil, 0
        session.trip = nil
        setTrip(session.name, nil)
        say("Back in your practice room.")
        return
    end
    local step
    if trip.home == 1648 and room == trainer then step = {"east", 1648}
    else step = backFromTrainer[room] end
    if not step then return fail("No verified walk back to practice room " .. trip.home .. ".") end
    issue(step[1], "walk", step[2])
end

local function tick()
    local name, room, vitals = game()
    if not session then return end
    if DGAutoLight then
        local waiting, finished = DGAutoLight.waiting(session)
        if waiting then return end
        if finished then
            local _, success = DGAutoLight.result()
            if success then session.items = nil end
        end
    end
    if name ~= session.name then return fail("Character changed.") end
    if (tonumber(vitals.hp) or 1) <= 0 then return fail("Character is down.") end
    local now = getEpoch()
    readRoundtime(vitals, now)
    local pending = session.pending
    if not pending or pending.kind ~= "skill" then readHudSkill(now) end
    if pending and pending.kind == "walk" and room == pending.value then
        session.room, session.moveFailures = room, 0
        finish()
        return
    end
    if room and room > 0 and room ~= session.room and session.stage ~= "training" then
        if not session.home and session.stage == "setup" then session.room = room
        else return fail("Room changed unexpectedly.") end
    end
    if pending then
        if now >= pending.deadline then
            if pending.kind == "light" and session.light ~= nil then return finish() end
            return fail("No confirmation for " .. pending.command .. ".")
        end
        return
    end
    if now < math.max(session.readyAt, session.gmcpReadyAt or 0) then return end
    if session.stage ~= "setup" and (not room or room <= 0) then return end
    if session.stage == "training" then
        if room == trainer and now >= session.trainingAt then
            session.room, session.trainingAt = room, now + 15
            if not session.skillAt or now - session.skillAt >= 12 then
                -- An accepted lesson started at zero. Confirm the new rank if the HUD hasn't.
                issue("skill", "skill")
            end
        end
    elseif session.stage == "setup" then
        if stance and stance.step("defensive", now) then return end
        setup()
    elseif session.stage == "practice" then
        if stance and stance.step("defensive", now) then return end
        practice()
    elseif session.stage == "outbound" or session.stage == "return" then travel(room) end
end

local function begin(name, room, trip)
    for _, entry in pairs(DGCombatPackages.entries) do
        if entry.name ~= "GrindQD" and entry.isRunning() then return say("Stop " .. entry.name .. " first.") end
    end
    session = { name = name, room = room, home = trip and trip.home or (room and room > 0 and room or nil), trip = trip,
        stage = trip and trip.stage or "setup", readyAt = getEpoch() + 0.4, probeLight = true }
    if session.stage == "training" then session.trainingAt = getEpoch() + 0.75 end
    timer = tempTimer(interval, tick, true)
    say("Started for " .. name .. (room and room > 0 and (" in room " .. room) or "") .. ".")
end

local function trainingLine(line)
    local trip = session.trip
    if session.pending and session.pending.kind == "train"
        and line == "there you are given advanced instruction in the quickdraw skill until your return." then
        trip.stage, session.stage = "training", "training"
        setTrip(session.name, trip)
        session.trainingAt = getEpoch() + 12
        finish()
        return true
    end
    if session.stage == "training" and (line:match("^as this character is out%-of%-play until ")
        or line:match("^it will take about .+ to complete your training")) then
        stop("Training started. GrindQD will return to your practice room when you log back in on this character.")
        return true
    end
    if session.stage == "training" and line:match("^because you are still a relative novice ") then
        session.trainingAt = math.max(session.trainingAt, getEpoch() + 3)
        return true
    end
end

local function skillLine(line, pending, now)
    local uses, rank = line:match("^%*?quickdraw%s+(%d+)%s+(%d+)$")
    if not uses then return end
    uses, rank = tonumber(uses), tonumber(rank)
    session.directSkillAt = os.time()
    recordSkill(uses, rank, now)
    if not pending or pending.kind ~= "skill" then return end
    if session.stage == "training" then
        session.trainingChecks = (session.trainingChecks or 0) + 1
        if session.trainingChecks >= 3 then
            return fail("Quickdraw training is still pending. Saved your practice room.")
        end
    end
    finish()
end

local function observe(raw)
    if not session then return end
    if stance then stance.observe(raw) end
    local line = raw:match("^[%s%c]*(.-)[%s%c]*$"):lower()
    local now, pending = getEpoch(), session.pending
    if DGAutoLight and DGAutoLight.waitForLocalLight(session, raw) then
        if pending and pending.kind == "light" then finish() end
        session.light = true
        return
    end
    local delay = tonumber(line:match("^%[([%d.]+) sec%. delay%]$"))
    if delay then
        session.readyAt = math.max(session.readyAt, now + delay + 0.12)
        if pending then pending.deadline = math.max(pending.deadline, session.readyAt + 5) end
        return
    end
    if line == "you now feel prepared to train further in quickdraw."
        or line == "you are ready to train your skill in quickdraw." then
        session.uses, session.ready = 0, true
    end
    if session.trip and trainingLine(line) then return end
    if session.stage == "practice" then
        if (line == "the area darkens." or line:match("^it's too dark")) and not findItem("lantern", true) then
            session.setupAgain, session.light = true, false
        elseif not DGAutoLight and line == "the area brightens." and findItem("lantern", true) then
            session.setupAgain, session.probeLight = true, true
        end
    end
    if line:match("^%*?quickdraw%s+%d+%s+%d+$") then return skillLine(line, pending, now) end
    if not pending then return end
    local kind = pending.kind
    if kind == "inventory" then return inventoryLine(raw:match("^%s*(.-)%s*$"), pending) end
    if kind == "skill" then return end
    if kind == "light" then
        if line:match("^it's too dark") or line:match("^this %a+ is not illuminated%.$") then
            session.light = false
            return finish()
        end
        if line:match("^this %a+ is illuminated%.$") then
            session.light = true
            return finish()
        end
    end
    if kind == "walk" and (line:match("blocks you from leaving") or line == "you cannot move in that direction.") then
        session.moveFailures = (session.moveFailures or 0) + 1
        if session.moveFailures >= 4 then return fail("The guild route is blocked.") end
        finish()
        session.readyAt = now + 1
        return
    end
    if kind == "train" then
        if line:match("^you cannot do that while in combat") or line:match("^you .- train .- while in combat") then
            finish()
            session.readyAt = now + 5
            return
        end
        if line:match("^you .-must wait") or line:match("^come back ")
            or line:match("^you .-come back later") or line:match("^you .-recently trained")
            or line:match("^you .-locked out") then
            finish()
            session.readyAt = now + 60
            say("Training is locked. Waiting 60 seconds before checking again.")
            return
        end
        if line:match("^you are not ready to advance") or line == "we do not offer that skill here."
            or line:match("^you don't have .+ additional training") or line:match("^you have not yet learned") then
            setTrip(session.name, nil)
            return fail(raw)
        end
    end

    local set = line:match("^the (.+) is now your ready weapon%.$")
    local removed = line:match("^you remove your (.+)%.$") or line:match("^you return your (.+)%.$")
        or line:match("^you sling your (.+)%.$") or line:match("^you unready your (.+)%.$")
    if kind == "ready rock" and set then
        if itemName(set) ~= session.rockName then return fail("The game readied a different item.") end
        session.rockReady = true
        local name, room, vitals = game()
        if name == session.name and room == session.room and (tonumber(vitals.hp) or 0) > 0
            and not (session.ready or session.setupAgain or shouldCheckSkill(now)) then
            -- Keep only one pair outstanding, even when ready imposes server roundtime.
            return issue("unready rock", "unready rock", nil, "ready rock")
        end
        return finish()
    end
    if kind == "unready rock" and removed and itemName(removed) == session.rockName then
        session.rockReady = false
        if session.uses and session.uses < 5 then
            session.nearCycles = (session.nearCycles or 0) + 1
        else
            session.nearCycles = 0
        end
        if pending.followup then
            pending.command, pending.kind, pending.followup = pending.followup, "ready rock", nil
            pending.deadline = math.max(pending.deadline, now + 6)
            return
        end
        return finish()
    end
    if kind == "remove weapon" and removed and itemName(removed) == pending.value.name then
        session.packWeapon = pending.value
        session.items = nil
        return finish()
    end
    if kind == "pack weapon" then
        local packed = line:match("^you place the (.+) within your .-backpack%.$")
        if packed and itemName(packed) == pending.value then
            session.packWeapon, session.items = nil, nil
            return finish()
        end
    end
    if (kind == "remove shield" or kind == "setup rock") and removed and itemName(removed) == pending.value
        or kind == "get rock" and line:match("^you remove .-rock from your .-backpack%.$")
        or kind == "get lantern" and line:match("^you remove .-lantern from your .-backpack%.$")
        or kind == "light lantern" and line:match("^you light the .-lantern%.$")
        or kind == "wear shield" and line:match("^you strap .+ to your .+arm%.$")
        or kind == "open" and line:match("^you open .-backpack%.$") then
        if kind == "wear shield" then session.shield = nil end
        if kind == "light lantern" and not session.home then session.light = nil end
        session.items = nil
        return finish()
    end
    if kind == "probe lantern" and line:match("^you extinguish your .-lantern%.$") then
        session.probeLight, session.light, session.items = nil, nil, nil
        return finish()
    end
    if line == "i don't see what you are referring to." or line:match("^you have no ")
        or line:match("^you don't have ") or line:match("^you cannot ") or line:match("^you can't ")
        or line:match("^you need to unready") or line:match("^your .+ hand isn't free")
        or line:match("^no room in your inventory") or line:match("^i see no ")
        or line:match("^%* type%-ahead queue full") or line == "** command queue cleared." then
        return fail(raw)
    end
end

local function event(name, callback)
    handlers[#handlers + 1] = registerAnonymousEventHandler(name, callback)
end

local function resumeSaved(expectedName, attempts)
    resumeTimer = nil
    if session then return end
    local name, room = game()
    local trip = savedTrips[expectedName:lower()]
    if not trip or trip.stage ~= "training" then return end
    if name and name:lower() == expectedName:lower() and room == trainer then return begin(name, room, trip) end
    if attempts < 10 then
        resumeTimer = tempTimer(1, function() resumeSaved(expectedName, attempts + 1) end)
    end
end

local output = tempRegexTrigger("^(.+)$", function()
    local line = matches[2]
    if session then
        observe(line)
    else
        local name = line:match("^Welcome to Dragon's Gate, (.+)!$")
        if name and savedTrips[name:lower()] then
            if resumeTimer then killTimer(resumeTimer) end
            resumeTimer = tempTimer(1, function() resumeSaved(name, 1) end)
        end
    end
end)
event("sysDisconnectionEvent", function()
    if stance then stance.reset() end
    stop("Disconnected.")
end)
event("sysDataSendRequest", function(_, command)
    if not session or sending then return end
    local verb = command:lower():match("^%s*(%a+)")
    if ({ ready=true, unready=true, wear=true, remove=true, get=true, take=true, drop=true,
        put=true, train=true, go=true, teleport=true, north=true, n=true, south=true, s=true,
        east=true, e=true, west=true, w=true, northeast=true, ne=true, southwest=true, sw=true,
        northwest=true, nw=true, southeast=true, se=true, up=true, down=true, out=true })[verb] then
        stop("Paused because you sent another equipment, movement, or training command.")
    end
end)

function GrindQD.isRunning() return session ~= nil end
GrindQD.stop = stop
function GrindQD.dispose()
    stop("Package unloaded.")
    if resumeTimer then killTimer(resumeTimer); resumeTimer = nil end
    killTrigger(output)
    for _, id in ipairs(handlers) do killAnonymousEventHandler(id) end
end

function GrindQD.pauseForUpdate()
    local snapshot = session and { name = session.name, room = session.room, readyAt = session.readyAt,
        packWeapon = session.packWeapon or (session.pending and session.pending.kind == "remove weapon"
            and session.pending.value or nil) }
    stop("Paused to apply the update.")
    return snapshot
end

function GrindQD.resumeAfterUpdate(snapshot)
    local name, room = game()
    if name == snapshot.name and room == snapshot.room then
        begin(name, room, savedTrips[name:lower()])
        if session then
            session.readyAt = math.max(session.readyAt, snapshot.readyAt or 0)
            session.packWeapon = snapshot.packWeapon
            say("Resumed after the update.")
        end
    end
end

function GrindQD.command(action)
    if action == "" then action = session and "stop" or "start" end
    if action == "stop" then
        if session then
            if session.stage ~= "training" then setTrip(session.name, nil) end
            return stop("Stopped.")
        end
        local name = game()
        if name and savedTrips[name:lower()] then
            setTrip(name, nil)
            return say("Canceled your saved training return.")
        end
        return say("Stopped.")
    end
    if action == "status" then
        if options.statusBox then
            local name = game()
            local trip = name and savedTrips[name:lower()]
            local rows = { { "Session", session and "RUNNING" or "STOPPED", session and "green" or "red" } }
            if session then
                local stages = { setup = "Preparing equipment", practice = "Practicing Quickdraw",
                    outbound = "Going to the trainer", training = "Training", ["return"] = "Returning to practice" }
                rows[#rows + 1] = { "Activity", stages[session.stage] or session.stage }
                rows[#rows + 1] = { "Practice room", session.home or "Checking" }
                rows[#rows + 1] = { "Quickdraw uses", session.uses or "Checking" }
            elseif trip then
                rows[#rows + 1] = { "Saved return room", trip.home, "yellow" }
            end
            if stance then
                local current, eligible = stance.status()
                rows[#rows + 1] = { "Stance eligible", eligible }
                rows[#rows + 1] = { "Combat stance", current }
            end
            return options.statusBox("GrindQD", options.version, rows)
        end
        if session then
            return say("Active (" .. session.stage .. "). Practice room " .. tostring(session.home or "checking") .. ". Quickdraw uses remaining: "
                .. tostring(session.uses or "checking") .. ".")
        end
        local name = game()
        local trip = name and savedTrips[name:lower()]
        return say(trip and ("Stopped. Saved training trip to practice room " .. trip.home .. ".") or "Stopped.")
    end
    if action == "start" then
        if session then return say("Already active.") end
        local name, room, vitals = game()
        if type(name) ~= "string" or not tonumber(vitals.hp) or tonumber(vitals.hp) <= 0 then
            return say("Log in and wait for GMCP character data.")
        end
        local trip = savedTrips[name:lower()]
        if trip and (not room or room <= 0) then return say("Wait for the current room before resuming the trainer trip.") end
        if room and room > 0 and not towardTrainer[room] and room ~= trainer then
            return say("Start in a Mercenary Guild practice corridor, such as room 1650.")
        end
        if not trip and room == trainer then return say("Start in one of the nearby practice rooms.") end
        return begin(name, room, trip)
    end
    say("grindqd toggles start and stop. Use grindqd status to check progress.")
end

return GrindQD
