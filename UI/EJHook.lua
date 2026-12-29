-- VoidCore: EJHook
-- Post-hooks into the Encounter Journal to auto-show/hide the panel when the
-- player navigates to a boss or dungeon.
--
-- Hook strategy:
--   hooksecurefunc("EJ_SelectEncounter", ...)  → raid boss view
--   hooksecurefunc("EJ_SelectInstance",  ...)  → dungeon / raid overview
--   hooksecurefunc("EJ_SetDifficulty",   ...)  → difficulty change while panel is open
--
-- The re-entry guard (LootPool._reentryGuard) is checked so that internal EJ
-- calls made during pool reads do not retrigger panel updates.
--
-- Season filter:
--   Only current-season M+ dungeons (from C_ChallengeMode rotation) and
--   current-tier raids trigger the panel.  Old-expansion content is ignored.
--   Filter logic lives in LootPool so the cache warmup can share it.
local _, VCA = ...

VCA.EJHook = {}

local EJHook = VCA.EJHook
EJHook._s = EJHook._s or {}
local _s = EJHook._s
_s.pendingReevaluate = _s.pendingReevaluate or false
_s.forcedRaidOverviewInstanceID = _s.forcedRaidOverviewInstanceID or nil
local EJ_TAB_DUNGEONS = 4
local EJ_TAB_RAIDS = 5

local function selectedTab(key,fallback)
    local tab=EncounterJournal[key]
    local id=type(tab)=="table" and tab.GetID and tab:GetID()
    local selected=PanelTemplates_GetSelectedTab and PanelTemplates_GetSelectedTab(EncounterJournal)
    if type(selected)~="number" then selected=EncounterJournal.selectedTab end
    return selected==((type(id)=="number" and id>0) and id or fallback)
end

local function IsEJOnInstanceListView()
    return EncounterJournal and EncounterJournal.instanceSelect and EncounterJournal.instanceSelect:IsShown()
end

-- The seasonal shortcut can display a dungeon or raid under a different tab
-- index. Only trust the instance id while the actual detail pane is visible.
local function VisibleInstance()
    local ej = EncounterJournal
    if ej and ej:IsShown() and ej.encounter and ej.encounter:IsShown()
        and not IsEJOnInstanceListView() and type(ej.instanceID) == "number" and ej.instanceID > 0 then
        return ej.instanceID
    end
end
local function IsEJDungeonsTabSelected()
    if not EncounterJournal or not EncounterJournal:IsShown() then
        return false
    end
    local id = VisibleInstance()
    if id then return VCA.LootPool.IsCurrentSeasonDungeon(id) end
    return selectedTab("dungeonsTab",EJ_TAB_DUNGEONS)
end

local function IsEJRaidsTabSelected()
    if not EncounterJournal or not EncounterJournal:IsShown() then
        return false
    end
    local id = VisibleInstance()
    if id then return VCA.LootPool.IsCurrentSeasonRaid(id) end
    return selectedTab("raidsTab",EJ_TAB_RAIDS)
end

local function IsCurrentSeasonRaidInstance(instanceID)
    return instanceID and instanceID > 0 and VCA.LootPool.IsCurrentSeasonRaid(instanceID)
end

local function IsCurrentSeasonDungeonInstance(instanceID)
    return instanceID and instanceID > 0 and VCA.LootPool.IsCurrentSeasonDungeon(instanceID)
end

-- Shared helper refs consumed by EJHookView.lua.
_s.IsEJOnInstanceListView = IsEJOnInstanceListView
_s.IsEJDungeonsTabSelected = IsEJDungeonsTabSelected
_s.IsEJRaidsTabSelected = IsEJRaidsTabSelected
_s.IsCurrentSeasonRaidInstance = IsCurrentSeasonRaidInstance
_s.IsCurrentSeasonDungeonInstance = IsCurrentSeasonDungeonInstance

-- ── Hook: boss encounter selected ────────────────────────────────────────────

hooksecurefunc("EJ_SelectEncounter", function(encounterID)
    if VCA.LootPool._reentryGuard then
        return
    end
    if not EncounterJournal or not EncounterJournal:IsShown() then
        return
    end

    local isRaid = EJ_InstanceIsRaid() == true

    if isRaid then
        local name, _, _, _, _, journalInstanceID = EJ_GetEncounterInfo(encounterID)
        if not name then
            return
        end

        if not VCA.LootPool.IsCurrentSeasonRaid(journalInstanceID) then
            VCA.Panel.Hide()
            EJHook.UpdateToggleVisibility()
            return
        end

        _s.forcedRaidOverviewInstanceID = nil
        VCA.RaidOverview.Hide()
        if VCA.EJHook.overviewToggleBtn then
            VCA.EJHook.overviewToggleBtn:Hide()
        end

        local difficultyID = EJ_GetDifficulty() or VCA.Difficulty.RAID_NORMAL
        VCA.Panel.SetContext(VCA.ContentType.RAID, encounterID, difficultyID, name, true -- is raid
        )
        if not VCA.Panel.IsMinimized() then
            VCA.Panel.Show()
        end
        if VCA.EJHook.toggleBtn then
            VCA.EJHook.toggleBtn:Show()
        end
        EJHook.UpdateToggleVisibility()
    else
        -- Dungeon boss clicked: show entire instance loot pool, not just this boss.
        local _, _, _, _, _, journalInstanceID = EJ_GetEncounterInfo(encounterID)
        if not journalInstanceID then
            return
        end

        if not VCA.LootPool.IsCurrentSeasonDungeon(journalInstanceID) then
            VCA.Panel.Hide()
            EJHook.UpdateToggleVisibility()
            return
        end

        _s.forcedRaidOverviewInstanceID = nil
        VCA.RaidOverview.Hide()
        if VCA.EJHook.overviewToggleBtn then
            VCA.EJHook.overviewToggleBtn:Hide()
        end

        local instanceName = EJ_GetInstanceInfo(journalInstanceID)
        if not instanceName then
            return
        end

        VCA.Panel.SetContext(VCA.ContentType.MYTHIC_PLUS, journalInstanceID, VCA.MythicPlusEJDifficulty, instanceName,
            false -- not a raid
        )
        if not VCA.Panel.IsMinimized() then
            VCA.Panel.Show()
        end
        if VCA.EJHook.toggleBtn then
            VCA.EJHook.toggleBtn:Show()
        end
        EJHook.UpdateToggleVisibility()
    end
end)

-- ── Hook: instance (dungeon / raid overview) selected ────────────────────────

hooksecurefunc("EJ_SelectInstance", function(instanceID)
    if VCA.LootPool._reentryGuard then
        return
    end
    if not EncounterJournal or not EncounterJournal:IsShown() then
        return
    end

    local name = EJ_GetInstanceInfo(instanceID)
    if not name then
        return
    end

    VCA.RaidOverview.Hide()

    local isRaid = IsCurrentSeasonRaidInstance(instanceID) or
        (not IsCurrentSeasonDungeonInstance(instanceID) and EJ_InstanceIsRaid() == true)

    if isRaid then
        -- Raid overview page: show the boss overview panel (not the per-boss panel).
        _s.forcedRaidOverviewInstanceID = instanceID
        VCA.Panel.Hide()
        if IsCurrentSeasonRaidInstance(instanceID) and not VCA.DungeonOverview.IsMinimized() then
            local difficultyID = EJ_GetDifficulty() or VCA.Difficulty.RAID_NORMAL
            VCA.RaidOverview.Show(instanceID, difficultyID)
        end
        if VCA.EJHook.toggleBtn then
            VCA.EJHook.toggleBtn:Hide()
        end
        if VCA.EJHook.overviewToggleBtn then
            if IsCurrentSeasonRaidInstance(instanceID) then
                VCA.EJHook.overviewToggleBtn:Show()
            else
                VCA.EJHook.overviewToggleBtn:Hide()
            end
        end
        EJHook.UpdateToggleVisibility()
        return
    end

    _s.forcedRaidOverviewInstanceID = nil

    if not IsCurrentSeasonDungeonInstance(instanceID) then
        VCA.Panel.Hide()
        EJHook.UpdateToggleVisibility()
        return
    end

    -- M+ / dungeon overview: show the panel for the whole instance pool.
    VCA.Panel.SetContext(VCA.ContentType.MYTHIC_PLUS, instanceID, VCA.MythicPlusEJDifficulty, name, false -- not a raid
    )
    if not VCA.Panel.IsMinimized() then
        VCA.Panel.Show()
    end
    if VCA.EJHook.toggleBtn then
        VCA.EJHook.toggleBtn:Show()
    end
    if VCA.EJHook.overviewToggleBtn then
        VCA.EJHook.overviewToggleBtn:Hide()
    end
    EJHook.UpdateToggleVisibility()
end)

-- ── Hook: difficulty changed while panel is open ──────────────────────────────
-- When the user changes the EJ difficulty dropdown for a raid, refresh the
-- panel's stored difficultyID so later probability reads use the right pool.

hooksecurefunc("EJ_SetDifficulty", function(difficultyID)
    if VCA.LootPool._reentryGuard then
        return
    end
    if VCA.RaidOverview.IsShown() then
        local instanceID = VisibleInstance()
        if IsEJOnInstanceListView() and IsEJRaidsTabSelected() then
            VCA.RaidOverview.Show(nil,difficultyID)
        elseif instanceID and IsCurrentSeasonRaidInstance(instanceID) then
            VCA.RaidOverview.Show(instanceID, difficultyID)
        end
    end
    if not VCA.Panel.IsShown() then
        return
    end
    if VCA.Panel.sourceType ~= VCA.ContentType.RAID then
        return
    end

    -- Update stored difficulty and re-apply context with the same source.
    if VCA.Panel.sourceID then
        local name = VCA.Panel.sourceLabel and VCA.Panel.sourceLabel:GetText() or ""
        VCA.Panel.SetContext(VCA.ContentType.RAID, VCA.Panel.sourceID, difficultyID, name, true)
    end
end)

-- ── Toggle button visibility ─────────────────────────────────────────────────

local syncFrame = CreateFrame("Frame")
syncFrame:RegisterEvent("PLAYER_LOGIN")
syncFrame:RegisterEvent("ADDON_LOADED")
syncFrame:RegisterEvent("CHALLENGE_MODE_MAPS_UPDATE")
local loggedIn,attached=false,false
syncFrame:SetScript("OnEvent", function(self, event, name)
    if event == "CHALLENGE_MODE_MAPS_UPDATE" then
        -- M+ rotation may have changed (new season); rebuild season state and
        -- invalidate in-session loot cache so future reads repopulate from fresh data.
        -- LiveSeason performs a debounced refresh and publishes only verified data.
        return
    end

    if event=="PLAYER_LOGIN" then
        self:UnregisterEvent("PLAYER_LOGIN")
        loggedIn=true
        if not EncounterJournal and EncounterJournal_LoadUI then EncounterJournal_LoadUI() end
    elseif not loggedIn or name~="Blizzard_EncounterJournal" then
        return
    end
    -- LoadUI can fire ADDON_LOADED synchronously, or the journal can
    -- be loaded on demand well after login. Attach exactly once.
    if attached or not EncounterJournal then return end
    attached=true
    self:UnregisterEvent("ADDON_LOADED")

    -- When the EJ closes, hide our panel with it.
    EncounterJournal:HookScript("OnHide", function()
        _s.forcedRaidOverviewInstanceID = nil
        VCA.Panel.Hide()
        VCA.DungeonOverview.Hide()
        VCA.RaidOverview.Hide()
        EJHook.UpdateToggleVisibility()
    end)

    -- When the EJ opens (or reopens), re-evaluate the current instance/encounter
    -- so the panel shows even if EJ_SelectInstance / EJ_SelectEncounter didn't fire.
    EncounterJournal:HookScript("OnShow", function()
        VCA.Panel.AnchorToEJ()
        EJHook.UpdateToggleVisibility()
        EJHook.ShowOverviewIfAllowed()
        EJHook.QueueReevaluateAndShow()
    end)

    -- Initial open / navigation can update instance state one frame later.
    -- Hook this to keep the panel in sync on the first EJ open in instances.
    if type(EncounterJournal_DisplayInstance) == "function" then
        hooksecurefunc("EncounterJournal_DisplayInstance", function()
            if not EncounterJournal or not EncounterJournal:IsShown() then
                return
            end
            EJHook.QueueReevaluateAndShow()
        end)
    end

    -- When the user navigates back to the instance list, hide the main panel
    -- and show the dungeon overview instead.
    if EncounterJournal.instanceSelect then
        EncounterJournal.instanceSelect:HookScript("OnShow", function()
            _s.forcedRaidOverviewInstanceID = nil
            VCA.Panel.Hide()
            if VCA.EJHook.toggleBtn then
                VCA.EJHook.toggleBtn:Hide()
            end
            EJHook.ShowOverviewIfAllowed()
            EJHook.UpdateToggleVisibility()
        end)
        EncounterJournal.instanceSelect:HookScript("OnHide", function()
            VCA.DungeonOverview.Hide()
            VCA.RaidOverview.Hide()
            EJHook.UpdateToggleVisibility()
            if EncounterJournal:IsShown() and not VCA.LootPool._reentryGuard then
                EJHook.QueueReevaluateAndShow()
            end
        end)
    end
    if EncounterJournal.encounter then
        EncounterJournal.encounter:HookScript("OnShow", function()
            if not VCA.LootPool._reentryGuard then EJHook.QueueReevaluateAndShow() end
        end)
    end

    -- When the user switches EJ tabs (Dungeons & Raids, Loot, Journeys, etc.),
    -- hide the panel and button directly. EJ state (instanceID) is still stale
    -- when this fires, so UpdateToggleVisibility would immediately re-show it.
    EventRegistry:RegisterCallback("EncounterJournal.TabSet", function()
        _s.forcedRaidOverviewInstanceID = nil
        VCA.Panel.Hide()
        VCA.DungeonOverview.Hide()
        VCA.RaidOverview.Hide()
        if VCA.EJHook.toggleBtn then
            VCA.EJHook.toggleBtn:Hide()
        end
        if VCA.EJHook.overviewToggleBtn then VCA.EJHook.overviewToggleBtn:Hide() end

        -- Tab switching updates EJ state asynchronously; re-check next frame.
        C_Timer.After(0, function()
            if not EncounterJournal or not EncounterJournal:IsShown() then
                return
            end

            if _s.IsEJDungeonsTabSelected() or _s.IsEJRaidsTabSelected() then
                if _s.IsEJOnInstanceListView() then
                    EJHook.ShowOverviewIfAllowed()
                else
                    EJHook.QueueReevaluateAndShow()
                end
            end

            EJHook.UpdateToggleVisibility()
        end)
    end, VCA.ADDON_NAME)

    -- Same icon and click target on the list and detail views.
    local function makeJournalButton()
        local btn = CreateFrame("Button", nil, EncounterJournal)
        btn:SetSize(36, 36)
        btn:SetFrameStrata("HIGH")
        btn:SetPoint("RIGHT", EncounterJournal.CloseButton, "LEFT", -4, 0)
        local texture = "Interface\\AddOns\\VoidCore\\icon.tga"
        local icon = btn:CreateTexture(nil, "ARTWORK")
        icon:SetSize(30, 30)
        icon:SetPoint("CENTER")
        icon:SetTexture(texture)
        local highlight = btn:CreateTexture(nil, "HIGHLIGHT")
        highlight:SetAllPoints(icon)
        highlight:SetTexture(texture)
        highlight:SetAlpha(0.24)
        highlight:SetBlendMode("ADD")
        return btn
    end

    local toggleBtn = makeJournalButton()
    toggleBtn:SetScript("OnClick", function()
        if VCA.Panel.IsMinimized() then
            VCA.Panel.SetMinimized(false)
            EJHook.ReevaluateAndShow()
        else
            VCA.Panel.SetMinimized(true)
            VCA.Panel.Hide()
        end
    end)

    toggleBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText(VCA.DISPLAY_NAME)
        if VCA.Panel.IsMinimized() then
            GameTooltip:AddLine(VCA.L["TOGGLE_SHOW"], 1, 1, 1)
        else
            GameTooltip:AddLine(VCA.L["TOGGLE_HIDE"], 1, 1, 1)
        end
        GameTooltip:Show()
    end)
    toggleBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    toggleBtn:Hide() -- hidden by default; shown when viewing relevant content
    VCA.EJHook.toggleBtn = toggleBtn

    -- ── Overview toggle button (instance-list view) ─────────────────────────
    local overviewToggleBtn = makeJournalButton()
    overviewToggleBtn:SetScript("OnClick", function()
        if not VCA.DungeonOverview.IsShown() and not VCA.RaidOverview.IsShown() then
            VCA.DungeonOverview.SetMinimized(false)
            EJHook.ShowOverviewIfAllowed()
        else
            VCA.DungeonOverview.SetMinimized(true)
            VCA.DungeonOverview.Hide()
            VCA.RaidOverview.Hide()
        end
        EJHook.UpdateToggleVisibility()
    end)

    overviewToggleBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText(VCA.DISPLAY_NAME)
        if VCA.DungeonOverview.IsMinimized() then
            GameTooltip:AddLine(VCA.L["TOGGLE_OVERVIEW_SHOW"], 1, 1, 1)
        else
            GameTooltip:AddLine(VCA.L["TOGGLE_OVERVIEW_HIDE"], 1, 1, 1)
        end
        GameTooltip:Show()
    end)
    overviewToggleBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    overviewToggleBtn:Hide()
    VCA.EJHook.overviewToggleBtn = overviewToggleBtn

    -- If the EJ is already open on login (rare), lock the anchor in now.
    if EncounterJournal:IsShown() then
        VCA.Panel.AnchorToEJ()
        EJHook.UpdateToggleVisibility()
        EJHook.QueueReevaluateAndShow()
    end
end)
