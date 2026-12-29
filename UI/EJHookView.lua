-- VoidCore: EJHookView
-- View-state helpers for Encounter Journal integration.
-- Loaded after EJHook.lua and uses EJHook._s shared state.
local _, VCA = ...
local EJHook = VCA.EJHook
local _s = EJHook._s

local IsEJOnInstanceListView = _s.IsEJOnInstanceListView
local IsEJDungeonsTabSelected = _s.IsEJDungeonsTabSelected
local IsEJRaidsTabSelected = _s.IsEJRaidsTabSelected
local IsCurrentSeasonRaidInstance = _s.IsCurrentSeasonRaidInstance
local IsCurrentSeasonDungeonInstance = _s.IsCurrentSeasonDungeonInstance

-- ── Toggle visibility ─────────────────────────────────────────────────────────

local function IsEJShowingRelevantContent()
    if not EncounterJournal or not EncounterJournal:IsShown() then
        return false
    end
    if not (IsEJDungeonsTabSelected() or IsEJRaidsTabSelected()) then
        return false
    end
    if IsEJOnInstanceListView() then
        return false
    end

    -- Keep the toggle visible while our loot panel is currently displayed.
    if VCA.Panel.IsShown() and VCA.Panel.sourceID and not VCA.RaidOverview.IsShown() then
        return true
    end

    local instanceID = EncounterJournal.instanceID
    if not instanceID or instanceID == 0 then
        return false
    end

    local isRaid = IsCurrentSeasonRaidInstance(instanceID) or
        (not IsCurrentSeasonDungeonInstance(instanceID) and EJ_InstanceIsRaid() == true)

    if isRaid then
        if not IsEJRaidsTabSelected() then
            return false
        end
        local encounterID = EncounterJournal.encounterID
        if not encounterID or encounterID == 0 then
            return VCA.Panel.IsShown() and VCA.Panel.sourceType == VCA.ContentType.RAID
        end
        local _, _, _, _, _, journalInstanceID = EJ_GetEncounterInfo(encounterID)
        return journalInstanceID==instanceID and VCA.LootPool.IsCurrentSeasonRaid(journalInstanceID)
    end

    if not IsEJDungeonsTabSelected() then
        return false
    end
    return IsCurrentSeasonDungeonInstance(instanceID)
end

local function IsEJShowingOverviewContext()
    if not EncounterJournal or not EncounterJournal:IsShown() then
        return false
    end

    if IsEJOnInstanceListView() then
        return IsEJDungeonsTabSelected() or IsEJRaidsTabSelected()
    end

    if not IsEJRaidsTabSelected() then
        return false
    end

    local instanceID = EncounterJournal.instanceID
    if not instanceID or instanceID == 0 then
        return false
    end

    local encounterID = EncounterJournal.encounterID

    -- Keep the overview toggle visible across current-season raid pages.
    if IsCurrentSeasonRaidInstance(instanceID) and
        ((not encounterID or encounterID == 0) or _s.forcedRaidOverviewInstanceID == instanceID) then
        return true
    end
    if IsCurrentSeasonRaidInstance(instanceID) and encounterID and encounterID>0 then
        local _,_,_,_,_,parent=EJ_GetEncounterInfo(encounterID)
        return parent~=instanceID
    end

    return false
end

function EJHook.UpdateToggleVisibility()
    -- Both buttons share an anchor. A stale encounterID while changing
    -- raids must never let the detail button cover the overview button.
    local overview=IsEJShowingOverviewContext()
    local btn = EJHook.toggleBtn
    if btn then
        if not overview and IsEJShowingRelevantContent() then
            btn:Show()
        else
            btn:Hide()
        end
    end

    local overviewBtn = EJHook.overviewToggleBtn
    if overviewBtn then
        overviewBtn:ClearAllPoints()
        overviewBtn:SetPoint("RIGHT", EncounterJournal.CloseButton, "LEFT", -4, 0)

        if overview then
            overviewBtn:Show()
        else
            overviewBtn:Hide()
        end
    end
end

-- ── Overview / re-evaluate helpers ───────────────────────────────────────────

function EJHook.ShowOverviewIfAllowed()
    VCA.DungeonOverview.Hide()
    VCA.RaidOverview.Hide()

    if not IsEJShowingOverviewContext() then
        return
    end
    if VCA.DungeonOverview.IsMinimized() then
        return
    end

    if IsEJOnInstanceListView() then
        if IsEJDungeonsTabSelected() then
            VCA.DungeonOverview.Show()
        elseif IsEJRaidsTabSelected() then
            VCA.RaidOverview.Show(nil,EJ_GetDifficulty())
        end
        return
    end

    local instanceID = EncounterJournal and EncounterJournal.instanceID
    if not instanceID or instanceID == 0 then
        VCA.DungeonOverview.Hide()
        return
    end

    if IsCurrentSeasonRaidInstance(instanceID) then
        local difficultyID = EJ_GetDifficulty() or VCA.Difficulty.RAID_NORMAL
        VCA.RaidOverview.Show(instanceID, difficultyID)
    end
end

function EJHook.ReevaluateAndShow()
    if not EncounterJournal or not EncounterJournal:IsShown() then
        return
    end
    if not (IsEJDungeonsTabSelected() or IsEJRaidsTabSelected()) then
        VCA.Panel.Hide()
        VCA.DungeonOverview.Hide()
        VCA.RaidOverview.Hide()
        return
    end
    if IsEJOnInstanceListView() then
        VCA.Panel.Hide()
        EJHook.ShowOverviewIfAllowed()
        return
    end
    VCA.Panel.AnchorToEJ()

    local instanceID = EncounterJournal.instanceID
    if not instanceID or instanceID == 0 then
        return
    end

    if IsEJShowingOverviewContext() then
        VCA.Panel.Hide()
        EJHook.ShowOverviewIfAllowed()
        return
    end

    local isRaid = IsCurrentSeasonRaidInstance(instanceID) or
        (not IsCurrentSeasonDungeonInstance(instanceID) and EJ_InstanceIsRaid() == true)

    if isRaid then
        local encounterID = EncounterJournal.encounterID
        if not encounterID or encounterID == 0 then
            VCA.Panel.Hide()
            EJHook.ShowOverviewIfAllowed()
            return
        end

        local name, _, _, _, _, journalInstanceID = EJ_GetEncounterInfo(encounterID)
        if not name then
            return
        end
        if journalInstanceID~=instanceID or not VCA.LootPool.IsCurrentSeasonRaid(journalInstanceID) then
            return
        end

        local difficultyID = EJ_GetDifficulty() or VCA.Difficulty.RAID_NORMAL
        VCA.Panel.SetContext(VCA.ContentType.RAID, encounterID, difficultyID, name, true)
        VCA.RaidOverview.Hide()
        VCA.Panel.Show()
    else
        if not VCA.LootPool.IsCurrentSeasonDungeon(instanceID) then
            return
        end

        local instanceName = EJ_GetInstanceInfo(instanceID)
        if not instanceName then
            return
        end

        VCA.Panel.SetContext(VCA.ContentType.MYTHIC_PLUS, instanceID, VCA.MythicPlusEJDifficulty, instanceName, false)
        VCA.RaidOverview.Hide()
        VCA.Panel.Show()
    end
end

function EJHook.QueueReevaluateAndShow()
    if _s.pendingReevaluate then
        return
    end
    _s.pendingReevaluate = true
    C_Timer.After(0, function()
        _s.pendingReevaluate = false
        -- The detail panel and the overview have independent minimize flags.
        -- Always resync the icon once Blizzard finishes switching pages.
        if not VCA.Panel.IsMinimized() or IsEJShowingOverviewContext() then
            EJHook.ReevaluateAndShow()
        else
            VCA.Panel.Hide()
            VCA.DungeonOverview.Hide()
            VCA.RaidOverview.Hide()
        end
        EJHook.UpdateToggleVisibility()
    end)
end

-- Exposed so LootPool.WarmCache can nudge EJ after cache/season readiness.
function EJHook.TryReevaluate()
    if not EncounterJournal or not EncounterJournal:IsShown() then
        return
    end
    EJHook.QueueReevaluateAndShow()
end
