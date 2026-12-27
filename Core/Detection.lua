-- Only actual BONUS_ROLL_RESULT events enter the automatic history.
local _, VCA = ...
local Data, MP, RAID = VCA.Data, VCA.ContentType.MYTHIC_PLUS, VCA.ContentType.RAID
local Detection = {}
VCA.Detection = Detection
local callback, viewed, prompt, promptTime, previous, exitTime
local lastLink, lastTime
local function DB() return _G[VCA.CHAR_DB_NAME] end

function Detection.SetOnItemDetectedCallback(fn) callback = fn end
function Detection.SetActiveSource(kind, id, diff)
    viewed = {sourceType=kind, sourceID=id, difficultyID=diff}
end
function Detection.ClearActiveSource() viewed = nil end
local pendingCache,pendingLevel,pendingContext
function Detection.NotePrompt(source,entry)
    pendingCache=entry and entry.displayItemID
    pendingLevel=entry and entry.treasureContextLevel
    pendingContext=entry and entry.itemContext
    prompt, promptTime = source, GetTime()
    lastLink = nil
end

local function activeLevel()
    local n = C_ChallengeMode and C_ChallengeMode.GetActiveKeystoneInfo()
    if type(n) == "number" and n > 0 then return n end
end

local function current(completing)
    local name, kind, diff, _, _, _, _, map = GetInstanceInfo()
    if kind == "raid" then diff = VCA.RaidLootDifficulty(diff) end
    local pool = VCA.LootPool
    if kind == "party" and (diff == 8 or diff == 23) then
        local id = pool.GetSeasonDungeonByInstanceID(map) or pool.GetSeasonDungeonByName(name)
        if id then
            local run = DB() and DB().lastKeystoneRun
            local level = activeLevel()
            if not level and run and run.sourceID == id and run.savedAt and time()-run.savedAt < 10800
                and (diff == 8 or run.status == "completed" or completing) then
                level = run.keyLevel
            end
            return {sourceType=MP, sourceID=id, difficultyID=VCA.MythicPlusEJDifficulty, keyLevel=level}
        end
    elseif kind == "raid" and VCA.EligibleRaidDifficulties[diff] then
        local id = pool.GetSeasonRaidByMapID(map) or pool.GetSeasonRaidByName(name)
        if id then return {raidInstanceID=id, difficultyID=diff} end
    end
end

function Detection.GetActiveSource()
    return current() or viewed
end

local function has(pool, item)
    for _, id in ipairs(pool or {}) do if id == item then return true end end
    return false
end

-- Preserve ambiguity. One item may occur on several bosses or difficulties.
-- Lookup never changes EJ selection and works before the item cache is warm.
function Detection.Resolve(e)
    local sd, diff = VCA.SeasonData, e.difficultyID
    if not sd or not e.itemID or not diff then return end
    if e.sourceType == MP and diff == VCA.MythicPlusEJDifficulty then
        local d = sd.dungeons[e.sourceID]
        if d and has(d.all, e.itemID) then return MP, e.sourceID end
    elseif VCA.EligibleRaidDifficulties[diff] and (e.raidInstanceID or e.sourceType == RAID) then
        local match
        for id, data in pairs(sd.raids) do
            if (not e.raidInstanceID or data.instanceID == e.raidInstanceID)
                and (not e.sourceID or id == e.sourceID) and has(data[diff], e.itemID)
                and not (VCA.LootPoolExclusions[id] and VCA.LootPoolExclusions[id][e.itemID]) then
                if match then return end
                match = id
            end
        end
        if match then return RAID, match end
    end
end

local function resolveHint(item, src)
    if not src then return end
    local e = {itemID=item, sourceType=src.sourceType, sourceID=src.sourceID, difficultyID=src.difficultyID,
               raidInstanceID=src.raidInstanceID, keyLevel=src.keyLevel}
    local kind, id = Detection.Resolve(e)
    if not kind then return end
    e.sourceType, e.sourceID = kind, id
    if kind == RAID then e.raidInstanceID = VCA.SeasonData.raids[id].instanceID end
    return e
end

local function rememberRun(completed)
    local db, src = DB(), current(completed)
    if not db or not src or src.sourceType ~= MP or not src.keyLevel then return end
    src.savedAt, src.status = time(), completed and "completed" or "running"
    db.lastKeystoneRun, previous = src, src
end

function Detection.CheckAndResetIfComplete(src, spec, tier)
    if not spec or spec == 0 or not src or (src.sourceType == MP and tier == nil) then return false end
    local kind, id, diff = src.sourceType, src.sourceID, src.difficultyID
    local pool = VCA.LootPool.GetItemsForSpec(kind,id,diff,VCA.SpecInfo.GetPlayerClassID(),spec)
    if not pool or #pool == 0 then return false end
    for _, item in ipairs(pool) do
        if not Data.IsObtainedForKeyTier(kind,id,diff,spec,item,tier) then return false end
    end
    Data.ClearSourceForKeyTier(kind,id,diff,nil,tier)
    -- Prevent explicit recovery from resurrecting an already completed cycle.
    for _, e in ipairs(Data.GetBonusRollLog()) do
        if e.difficultyID == diff and Data.Tier(e) == tier then
            local k, s = Detection.Resolve(e)
            if not e.archived and k == kind and s == id then e.closed = true end
        end
        if e == src then break end
    end
    return true
end

local function apply(e, live)
    if e.manual or e.closed or e.archived or not e.specID or e.specID == 0 then return end
    local kind,id = Detection.Resolve(e)
    if not kind then return end
    local diff, item, spec, tier = e.difficultyID, e.itemID, e.specID, Data.Tier(e)
    if kind == MP and tier == nil then return end
    local pool = VCA.LootPool.GetItemsForSpec(kind,id,diff,VCA.SpecInfo.GetPlayerClassID(),spec)
    if not has(pool,item) then return end
    e.sourceType, e.sourceID = kind, id
    if kind == RAID then e.raidInstanceID = VCA.SeasonData.raids[id].instanceID end
    local known = Data.IsObtainedForKeyTier(kind,id,diff,spec,item,tier)
    if not live and known then return false end
    if live then e.wanted = Data.GetSelectedItems(kind,id,diff)[item] == true end
    Data.PropagateObtainedToAllSpecs(kind,id,diff,item,tier)
    e.poolReset = Detection.CheckAndResetIfComplete(e, spec, tier) or nil
    e.applied, e.unverified = true, nil
    if live and callback then
        callback(item, e)
        local panel = kind==MP and VCA.DungeonOverview or VCA.RaidOverview
        if panel and panel.frame and panel.frame:IsShown() then panel.Refresh() end
    end
    return true
end

-- User-initiated recovery only. Never run when warming caches or on another roll.
function Detection.ReplayBonusRollLog(verbose)
    local n = 0
    for _,e in ipairs(Data.GetBonusRollLog()) do
        if apply(e,false) then n = n + 1 end
    end
    if verbose then print("|cffbb8cff虚空核心|r 已从历史补录 "..n.." 条。") end
end

local function reward(kind, link, quantity, spec)
    if (issecretvalue and (issecretvalue(kind) or issecretvalue(link))) or kind ~= "item"
        or type(link) ~= "string" or not DB() then return end
    local item = tonumber(link:match("|Hitem:(%d+)") or link:match("^item:(%d+)"))
    if not item then return end
    local now = GetTime()
    if link == lastLink and now - lastTime < 1 then return end
    lastLink, lastTime = link, now
    if (issecretvalue and issecretvalue(spec)) or type(spec) ~= "number" or spec <= 0 then
        spec = VCA.SpecInfo.GetEffectiveLootSpecID()
    end
    local here = current()
    local fresh=promptTime and now-promptTime<=90
    local hint = fresh and prompt or nil
    local cache=fresh and pendingCache or nil
    local level,ctx=pendingLevel,pendingContext
    prompt,promptTime,pendingCache,pendingLevel,pendingContext=nil,nil,nil,nil,nil
    local src = resolveHint(item,hint)
    if src and src.sourceType == MP and here and here.sourceID == src.sourceID then
        src.keyLevel = src.keyLevel or here.keyLevel
    end
    src = src or resolveHint(item,here)
    if not src and not here and previous and exitTime and now-exitTime <= VCA.DETECTION_WINDOW_SECONDS then
        src = resolveHint(item,previous)
    end
    -- Keep raw instance evidence even if it cannot identify a single encounter.
    local raw = hint or here
    if not src and raw then
        src = {raidInstanceID=raw.raidInstanceID, difficultyID=raw.difficultyID, keyLevel=raw.keyLevel}
    end
    if src and src.sourceType==MP and cache and ctx==16 and type(level)=="number" and level>0 then
        src.keyLevel=level
    end
    local e = Data.LogBonusRoll(item,link,spec,src)
    if not e then return end
    if apply(e,true) then
        local diff=({[3]=14,[5]=15,[6]=16,[16]=23})[ctx]
        if cache and diff==e.difficultyID then VCA.LiveSeason.Learn(e,cache) end
    else
        e.unverified = true
        print("|cffbb8cff虚空核心|r 已记录 "..link.."，未能核实掉落信息，掉落池未修改。")
    end
    if VCA.History then VCA.History.Changed() end
end

local frame = CreateFrame("Frame")
for _,event in ipairs({"BONUS_ROLL_RESULT","PLAYER_ENTERING_WORLD","CHALLENGE_MODE_START",
                       "CHALLENGE_MODE_COMPLETED","CHALLENGE_MODE_RESET"}) do frame:RegisterEvent(event) end
frame:SetScript("OnEvent", function(_,event,...)
    if event == "BONUS_ROLL_RESULT" then return reward(...) end
    if not DB() then return end
    if event == "CHALLENGE_MODE_RESET" then
        DB().lastKeystoneRun, previous, prompt, promptTime = nil,nil,nil,nil
    elseif event == "CHALLENGE_MODE_START" then
        DB().lastKeystoneRun, prompt, promptTime = nil,nil,nil
        rememberRun(false)
    elseif event == "CHALLENGE_MODE_COMPLETED" then
        rememberRun(true)
    else
        local src = current()
        if src then
            previous, exitTime = src, nil
            if src.sourceType == MP and activeLevel() then rememberRun(false) end
            if src.sourceType ~= MP then DB().lastKeystoneRun = nil end
        else
            exitTime = exitTime or GetTime()
            DB().lastKeystoneRun = nil
        end
    end
end)

