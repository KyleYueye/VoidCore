-- VoidCore: Init
-- Bootstrap: SavedVariables initialisation, login event handling, and
-- the public slash-command interface.  Loaded last so every other module
-- is available when this code runs.
local addonName, VCA = ...
local L = VCA.L

-- ── SavedVariables defaults ───────────────────────────────────────────────────

local function GetDefaults()
    return {
        schemaVersion = VCA.SCHEMA_VERSION,
        seasonFingerprint = nil,
        obtained = {},
        selectedItems = {}, -- { ["TYPE:sourceID:diffID"] = { [itemID]=true, ... } }
        bonusRollLog = {}, -- raw BONUS_ROLL_RESULT entries for manual verification
        minimized = false,
        overviewMinimized = false
    }
end

local function GetGlobalDefaults()
    return {
        reminderEnabled = true,
        bonusRollConfirmEnabled = false,
        brcSpecListEnabled = true
    }
end

-- Apply any future schema migrations here.
local function MigrateDB(db)
    if db.schemaVersion == VCA.SCHEMA_VERSION then
        return
    end
    if (db.schemaVersion or 1) < 2 then
        -- v1→v2: insert specID=0 segment into obtained keys that lack it.
        VCA.Data.MigrateV1Keys(db)
    end
    db.schemaVersion = VCA.SCHEMA_VERSION
end

local function InitDB()
    -- Account-wide settings DB
    if type(_G[VCA.GLOBAL_DB_NAME]) ~= "table" then
        _G[VCA.GLOBAL_DB_NAME] = GetGlobalDefaults()
    else
        local gdb = _G[VCA.GLOBAL_DB_NAME]
        if gdb.reminderEnabled == nil then
            gdb.reminderEnabled = true
        end
        if gdb.bonusRollConfirmEnabled == nil then
            gdb.bonusRollConfirmEnabled = false
        end
        if gdb.brcSpecListEnabled == nil then
            gdb.brcSpecListEnabled = true
        end
    end

    -- Per-character DB
    if type(_G[VCA.CHAR_DB_NAME]) ~= "table" then
        _G[VCA.CHAR_DB_NAME] = GetDefaults()
    else
        MigrateDB(_G[VCA.CHAR_DB_NAME])
        -- Ensure required top-level keys are present (handles sparse old saves).
        _G[VCA.CHAR_DB_NAME].obtained = _G[VCA.CHAR_DB_NAME].obtained or {}
        _G[VCA.CHAR_DB_NAME].selectedItems = _G[VCA.CHAR_DB_NAME].selectedItems or {}
        _G[VCA.CHAR_DB_NAME].bonusRollLog = _G[VCA.CHAR_DB_NAME].bonusRollLog or {}
        -- seasonFingerprint may be absent in saves from older versions; nil is fine.
        if _G[VCA.CHAR_DB_NAME].minimized == nil then
            _G[VCA.CHAR_DB_NAME].minimized = false
        end
        if _G[VCA.CHAR_DB_NAME].overviewMinimized == nil then
            _G[VCA.CHAR_DB_NAME].overviewMinimized = false
        end
    end
end

-- ── Bootstrap event handler ───────────────────────────────────────────────────

local initFrame = CreateFrame("Frame")
initFrame:RegisterEvent("ADDON_LOADED")
initFrame:RegisterEvent("PLAYER_ENTERING_WORLD")

local function IsSafeWarmupContext()
    local inInstance = IsInInstance()
    return inInstance ~= true
end

local _deferredWarmAttempts = 0
local _maxDeferredWarmAttempts = 8

local function StartDeferredWarmup()
    if not IsSafeWarmupContext() then
        return
    end

    VCA.LootPool.WarmCache()
end

local function ScheduleDeferredWarmup(delay)
    C_Timer.After(delay, function()
        if IsSafeWarmupContext() then
            StartDeferredWarmup()
            return
        end

        _deferredWarmAttempts = _deferredWarmAttempts + 1
        if _deferredWarmAttempts < _maxDeferredWarmAttempts then
            -- Keep retrying gently so we eventually warm after leaving instances.
            ScheduleDeferredWarmup(5)
        end
    end)
end

-- Guard so zone transitions after the first world-enter do not re-run startup
-- season validation.
local _hasInitializedWorld = false

-- Keep independent character pools rather than resetting on every PTR hotfix.
-- An incomplete or changed dungeon list within one season is not a season reset.
function VCA.SyncSeason()
    local db=_G[VCA.CHAR_DB_NAME]
    local fp=VCA.LootPool.GetSeasonFingerprint()
    if not db or not fp then return end
    local sd=VCA.SeasonData
    if not sd.live then
        db.seasonFingerprint=db.seasonFingerprint or fp
        return
    end
    local function rotation(f)
        local ids={}
        for id in (f or ""):gmatch("d(%d+)") do ids[#ids+1]=tonumber(id) end
        table.sort(ids)
        return table.concat(ids,",")
    end
    local oldList=rotation(db.seasonFingerprint)
    local oldKey=db.ptrKey or ("maps/"..oldList)
    local key=sd.season and ("season/"..sd.season) or ("maps/"..sd.rotation)
    if oldList==sd.rotation and (not sd.season or not db.ptrSeason) then
        if not sd.season and db.ptrSeason then key=oldKey end
        for _,entry in ipairs(db.bonusRollLog) do
            if entry.ptrKey==oldKey then entry.ptrKey=key end
        end
        oldKey=key
    end
    if oldKey~=key and oldList~="" then
        db.ptrBanks=db.ptrBanks or {}
        db.ptrBanks[oldKey]={obtained=db.obtained,selectedItems=db.selectedItems,
            manualKeyLevels=db.manualKeyLevels,obtainedBackup=db.obtainedBackup,undoPool=db.undoPool}
        local bank=db.ptrBanks[key] or {}
        db.ptrBanks[key]=nil
        db.obtained,db.selectedItems=bank.obtained or {},bank.selectedItems or {}
        db.obtainedBackup,db.manualKeyLevels,db.undoPool=bank.obtainedBackup,bank.manualKeyLevels,bank.undoPool
        db.lastKeystoneRun=nil
        for _,entry in ipairs(db.bonusRollLog) do
            if not entry.archived or entry.ptrKey then
                entry.ptrKey=entry.ptrKey or oldKey
                entry.archived=entry.ptrKey~=key or nil
            end
        end
        print("|cffbc9aff虚空核心|r 已切换赛季，旧掉落池和收藏已单独保留。")
    end
    db.ptrKey,db.seasonFingerprint=key,fp
    db.ptrSeason=sd.season or (key==oldKey and db.ptrSeason or nil)
end

initFrame:SetScript("OnEvent", function(self, event, ...)
    if event == "ADDON_LOADED" then
        if (...) ~= addonName then
            return
        end
        InitDB()
        self:UnregisterEvent("ADDON_LOADED")

    elseif event == "PLAYER_ENTERING_WORLD" then
        -- Run only once per session. BuildSeasonFilter is called immediately
        -- (works inside instances); WarmCache is deferred until outside instances.
        if _hasInitializedWorld then
            return
        end
        _hasInitializedWorld = true

        -- Always build the season filter immediately so the Reminder and other
        -- features work even when logging in directly inside an instance.
        VCA.LootPool.BuildSeasonFilter()

        VCA.SyncSeason()

        -- A saved seasonal pool is already indexed. Resolve names and icons on
        -- demand instead of requesting every item again at login.
        VCA.History.Changed()
        if not VCA.SeasonData.live then ScheduleDeferredWarmup(4) end

        -- Notify any future UI layer that the backend is ready.
        if VCA.OnBackendReady then
            VCA.OnBackendReady()
        end
    end
end)

-- ── Public API ────────────────────────────────────────────────────────────────

-- Wipe all obtained item data for this character (exposed to slash command
-- and the UI "Reset" button when it is built).
local function refresh()
    for _,panel in ipairs({VCA.Panel,VCA.DungeonOverview,VCA.RaidOverview}) do
        if panel.frame and panel.frame:IsShown() then panel.Refresh() end
    end
    VCA.History.Changed()
end
local function changePool(op)
    if VCA.VoidcacheScan.IsRunning() or VCA.VoidcacheScan.IsRaidRunning() then
        print("|cffbb8cff虚空核心|r 请等待扫描结束。")
        return
    end
    local db = _G[VCA.CHAR_DB_NAME]
    local copy = {}
    for key,val in pairs(db.obtained) do copy[key] = val end
    local prior = db.undoPool
    if op == "undo" then
        if not prior then print("没有可撤销的操作。") return end
        db.obtained = prior
    elseif op == "reset" then
        db.obtained = {}
    elseif op == "restore" then
        if not VCA.VoidcacheScan.RestoreBackup() then print(L["RESTORE_NO_BACKUP"]) return end
    else
        VCA.Detection.ReplayBonusRollLog(true)
    end
    db.undoPool = copy
    print("|cffbb8cff虚空核心|r 当前掉落池已更新，输入 /vca undo 可撤销。")
    refresh()
end

local confirmText = {
    reset="清空当前角色的已获取标记？保留拾取记录、心愿装备和设置。",
    restore="恢复上次扫描前的标记？对应范围内后续的改动会被覆盖。",
    replaylog="将本赛季可识别的自动记录补到当前掉落池？这可能重新标记手动取消或扫描清除的装备。",
    undo="恢复上次重置、还原或补录前的掉落池？这会覆盖之后的标记。"
}
StaticPopupDialogs.VCA_CHANGE_POOL = {
    text="%s", button1=YES, button2=NO, timeout=0, whileDead=true, hideOnEscape=true,
    OnAccept=function(_,op) changePool(op) end
}

-- Optional repair operation. Unlike the journal refresh this can change
-- loot specialization and obtained flags, so it stays explicitly opt-in.
StaticPopupDialogs.VCA_VERIFY_CACHES = {
    text="%s",button1="核对",button2="取消",timeout=0,hideOnEscape=true,
    OnAccept=function(_,diff)
        local scan=VCA.VoidcacheScan
        if not scan.CanScan() then print("请在副本外脱战后重试。") return end
        if diff==23 then scan.Start()
        elseif VCA.EligibleRaidDifficulties[diff] then scan.StartRaid(diff) end
    end
}
local function verifyCaches(msg)
    local arg=msg:match("^%s*%S+%s*(.-)%s*$")
    local diff=({[""]=23,["14"]=14,["15"]=15,["16"]=16})[arg]
    if not diff then print("/vca sync  地下城    /vca sync 14、15 或 16  团本") return end
    local scan=VCA.VoidcacheScan
    if not scan.CanScan() then print("请在副本外脱战后重试。") return end
    if scan.IsRunning() or scan.IsRaidRunning() then print("正在核对宝箱。") return end
    local scope=({[23]="地下城高层",[14]="普通团本",[15]="英雄团本",[16]="史诗团本"})[diff]
    StaticPopup_Show("VCA_VERIFY_CACHES","根据已知宝箱核对"..scope.."的已获取标记？\n\n会临时切换拾取专精，更新前自动备份。",nil,diff)
end
SLASH_VOIDCORE1 = "/vca"
SLASH_VOIDCORE2 = "/voidcore"
SLASH_VOIDCORE3 = "/voidcoreadvisor"

SlashCmdList["VOIDCORE"] = function(msg)
    local cmd = (msg:match("^%s*(%S+)") or ""):lower()

    if cmd=="season" then return VCA.LiveSeason.Status()
    elseif cmd=="refresh" then return VCA.LiveSeason.Refresh()
    elseif cmd=="sync" then return verifyCaches(msg)
    elseif cmd=="addraid" then return VCA.LiveSeason.Refresh(true)
    elseif confirmText[cmd] then
        StaticPopup_Show("VCA_CHANGE_POOL", confirmText[cmd], nil, cmd)
    elseif cmd == "count" then
        local auto, manual = 0,0
        for _,e in ipairs(VCA.Data.GetBonusRollLog()) do
            if e.manual then manual=manual+1 else auto=auto+1 end
        end
        print(("|cffbb8cff虚空核心|r 本角色自动记录 %d 次，手动 %d 条，当前掉落池 %d 件（按来源、难度和物品去重）。"):format(auto,manual,VCA.Data.GetTotalObtainedCount()))
    elseif cmd == "spec" then
        -- Debug: print which spec will be used for loot.
        local specID = VCA.SpecInfo.GetEffectiveLootSpecID()
        local rawID = VCA.SpecInfo.GetRawLootSpecID()
        local suffix = rawID == 0 and L["FOLLOWS_ACTIVE_SPEC"] or ""
        print("|cff9370DB" .. VCA.DISPLAY_NAME .. "|r " .. string.format(L["SPEC_FORMAT"], specID or "unknown", suffix))

    elseif cmd == "source" then
        -- Debug: print the currently active detection source.
        local src = VCA.Detection.GetActiveSource()
        if src then
            print("|cff9370DB" .. VCA.DISPLAY_NAME .. "|r " ..
                      string.format(L["SOURCE_FORMAT"], src.sourceType or "RAID", src.sourceID or src.raidInstanceID or "?", src.difficultyID or "?"))
        else
            print("|cff9370DB" .. VCA.DISPLAY_NAME .. "|r " .. L["NO_ACTIVE_SOURCE"])
        end

    elseif cmd == "rolls" or cmd == "history" or cmd == "log" then
        VCA.History.Open(msg:match("^%s*%S+%s*(.-)%s*$"))
    elseif cmd == "print" then
        -- Print raw bonus roll event log for manual verification.
        local log = VCA.Data.GetBonusRollLog()
        if #log == 0 then
            print("|cff9370DB" .. VCA.DISPLAY_NAME .. "|r 还没有拾取记录。")
        else
            print("|cff9370DB" .. VCA.DISPLAY_NAME .. "|r 拾取记录共 " .. #log .. " 条，按时间从早到晚排列。")
            for i, entry in ipairs(log) do
                local ts = date("%Y-%m-%d %H:%M:%S", entry.timestamp)
                local src = "来源未知"
                local k,id=VCA.Detection.Resolve(entry)
                if k and id and entry.difficultyID then
                    local names=k=="RAID" and VCA.SeasonData.raidEncounterCacheNames or VCA.SeasonData.dungeonVoidcacheNames
                    src = ((names and names[id]) or tostring(id)) .. " 难度 " .. entry.difficultyID
                    if entry.keyLevel then
                        src = src .. " +" .. entry.keyLevel
                    end
                end
                if entry.manual then
                    src = src .. " [手动]"
                end
                local spec = entry.specID and entry.specID>0 and (select(2,GetSpecializationInfoByID(entry.specID)) or "—") or "—"
                print(string.format("  [%d] %s  %s  %s  %s", i, ts,
                    entry.itemLink or ("itemID=" .. tostring(entry.itemID)), spec, src))
            end
        end

    elseif cmd == "version" then
        print("|cff9370DB" .. VCA.DISPLAY_NAME .. "|r " .. string.format(L["VERSION_FORMAT"], VCA.VERSION))

    elseif cmd == "reminder" then
        -- Force-evaluate the reminder, ignoring the already-shown guard.
        VCA.Reminder.ForceEvaluate()

    else
        print("|cff9370DB" .. VCA.DISPLAY_NAME .. "|r " .. L["HELP_HEADER"])
        print("  /vca season 查看赛季    /vca refresh 更新赛季副本    /vca addraid 补充当前团本")
        print("  /vca sync 核对地下城宝箱    /vca sync 14/15/16 核对团本宝箱")
        print("  /vca rolls [关键词]  打开拾取记录    /vca print  输出到聊天框")
        print("  /vca undo  撤销上一次重置、还原或补录")
        print(L["HELP_RESET"])
        print(L["HELP_COUNT"])
        print(L["HELP_SPEC"])
        print(L["HELP_SOURCE"])
        print(L["HELP_VERSION"])
        print(L["HELP_REPLAYLOG"])
        print(L["HELP_RESTORE"])
    end
end
