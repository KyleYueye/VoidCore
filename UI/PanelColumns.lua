-- VoidCore: PanelColumns
-- Populate and refresh logic for the two panel columns.
-- Loaded after Panel.lua.  Accesses shared widget/state references via
-- Panel._s (a table set up by Panel.lua before this file is loaded).
local _, VCA = ...
local L = VCA.L
local Panel = VCA.Panel
local _s = Panel._s

-- Column-layout constants (must match Panel.lua).
local ROW_H = _s.ROW_H
local PADDING = 12

-- ── Scrollbar ──────────────────────────────────────────────────────────────────

local function UpdateScrollbar()
    local childH = _s.itemScrollChild:GetHeight()
    local frameH = _s.itemScrollFrame:GetHeight()
    if childH <= frameH or frameH <= 0 then
        _s.scrollTrack:Hide()
        _s.scrollThumb:Hide()
        return
    end
    _s.scrollTrack:Show()
    _s.scrollThumb:Show()
    local thumbRatio = frameH / childH
    local thumbH = math.max(20, frameH * thumbRatio)
    _s.scrollThumb:SetHeight(thumbH)
    local scrollRange = childH - frameH
    local current = _s.itemScrollFrame:GetVerticalScroll()
    local trackSpace = frameH - thumbH
    local offset = (current / scrollRange) * trackSpace
    _s.scrollThumb:ClearAllPoints()
    _s.scrollThumb:SetPoint("TOPRIGHT", _s.itemScrollFrame, "TOPRIGHT", 5, -offset)
end

Panel.UpdateScrollbar = UpdateScrollbar

-- ── Populate item column ───────────────────────────────────────────────────────

local function PopulateItemColumn(sourceType, sourceID, difficultyID, isHighTier, keyLevel)
    _s.HideAllItemRows()

    local classID = VCA.SpecInfo.GetPlayerClassID()
    local trustedItemSet=VCA.Data.EligibleItems(sourceType,sourceID,difficultyID)
    local specs=VCA.SpecInfo.GetPlayerSpecs()
    wipe(_s.pendingItems)
    -- Build set of item IDs lootable by selected specs (if any).
    local specFilterSet -- nil when no spec filter is active
    if next(_s.selectedSpecIDs) then
        specFilterSet = {}
        for specID in pairs(_s.selectedSpecIDs) do
            local specItemIDs = VCA.LootPool.GetItemsForSpec(sourceType, sourceID, difficultyID, classID, specID)
            for _, id in ipairs(specItemIDs) do
                specFilterSet[id] = true
            end
        end
    end
    -- Fetch enriched item data with class filter so the EJ returns only items
    -- relevant to this class (all specs).  Using the class filter ensures the
    -- client has cached data (name, icon) for every item returned.
    local displayItems
    if sourceType == VCA.ContentType.RAID then
        displayItems = VCA.LootPool.GetEncounterItems(sourceID, difficultyID, classID, 0)
    else
        displayItems = VCA.LootPool.GetInstanceItems(sourceID, difficultyID, classID, 0).all
    end

    -- Show the union of class and spec items, once each.
    local filteredItems,seen={},{}
    local total,favorites=0,0
    for id in pairs(trustedItemSet) do
        total=total+1
        if _s.selectedItemIDs[id] then favorites=favorites+1 end
    end
    if favorites==0 then _s.onlyFavorites=false end
    _s.clearItemBtn:SetShown(total>0)
    _s.clearItemBtn:SetText(_s.onlyFavorites and "显示全部" or "只看收藏")
    if favorites>0 then _s.clearItemBtn:Enable() else _s.clearItemBtn:Disable() end
    local function add(item)
        local id=item.itemID
        if seen[id] or not trustedItemSet[id] or (_s.onlyFavorites and not _s.selectedItemIDs[id]) then return end
        seen[id]=true
        filteredItems[#filteredItems+1]=item
    end
    for _,item in ipairs(displayItems) do add(item) end
    for id in pairs(trustedItemSet) do
        if not seen[id] then add({itemID=id,name="",slot=""}) end
    end
    displayItems=filteredItems
    -- Sort by equipment slot: head first, trinkets last.
    table.sort(displayItems, function(a, b)
        local oa = _s.GetSlotSortOrder(a.itemID)
        local ob = _s.GetSlotSortOrder(b.itemID)
        if oa ~= ob then
            return oa < ob
        end
        return (a.name or "") < (b.name or "")
    end)

    local colW = _s.LeftColWidth()
    local rowTop = 0
    for _, item in ipairs(displayItems) do
        local obtained,obtainedMigrated = VCA.Data.IsObtainedForRoll(
            sourceType,sourceID,difficultyID,item.itemID,isHighTier,specs)
        local row = _s.GetOrCreateItemRow(_s.itemRows, _s.itemScrollChild)
        row.frame:SetWidth(colW - PADDING)
        row.frame:ClearAllPoints()
        row.frame:SetPoint("TOPLEFT", _s.itemScrollChild, "TOPLEFT", 0, -rowTop)
        row.frame:Show()

        -- Selection highlight
        row.frame.itemID = item.itemID
        local reward=VCA.Reward.Preview(sourceType,sourceID,difficultyID,item.itemID,keyLevel)
        if reward.waiting then _s.pendingItems[item.itemID]=true end
        row.frame.itemLink = reward.link or item.link or ""
        row.frame.itemSlot = (reward.slot and _G[reward.slot]) or item.slot or ""
        row.checkbox:Show()
        row.favorite:Show()
        local active=_s.selectedItemIDs[item.itemID]
        VCA.Style.SetStar(row.star,active)
        if active then
            row.selHighlight:SetColorTexture(1,.67,.25,.13)
            row.selHighlight:Show()
        else
            row.selHighlight:Hide()
        end

        -- (OnClick is wired once at row creation inside GetOrCreateItemRow.)

        -- Icon (info.icon is a fileID number in the current EJ API)
        local texture=reward.icon or item.icon
        if texture and texture~=0 and texture~="" then
            row.icon:SetTexture(texture)
        else
            row.icon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
        end

        local quality=reward.quality
        local name=reward.name or (item.name~="" and item.name) or ("物品 "..item.itemID)
        row.nameLabel:SetText((quality and _s.QualityColor(quality) or "|cffc4cbe1")..name.."|r")
        local slot=row.frame.itemSlot
        row.detail:SetText("|cffb4bad2"..slot.."|r"..
            (obtained and "   |cff84d4ab已获取|r" or ""))

        -- Quality border on the icon
        if ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality] then
            local c = ITEM_QUALITY_COLORS[quality]
            row.iconBorder:SetVertexColor(c.r, c.g, c.b)
            row.iconBorder:Show()
        else
            row.iconBorder:Hide()
        end

        -- Obtained checkbox
        row.checkbox:SetChecked(obtainedMigrated and "migrated" or obtained)
        row.checkbox.itemID = item.itemID
        row.checkbox.itemLink = row.frame.itemLink
        row.checkbox.itemLevel = reward.level
        row.checkbox.keyLevel=keyLevel
        row.checkbox.sourceType = sourceType
        row.checkbox.sourceID = sourceID
        row.checkbox.diffID = difficultyID
        row.checkbox.isHighTier = isHighTier
        row.checkbox.isObtained = obtained
        -- Obtained loot icon button tooltip: list which specs have it obtained.
        row.checkbox.specs = specs
        row.checkbox:SetScript("OnEnter", function(self)
            local obtainedSpecs = {}
            for _, sp in ipairs(self.specs) do
                if VCA.Data.IsObtainedForKeyTier(self.sourceType, self.sourceID, self.diffID, sp.specID, self.itemID,
                    self.isHighTier) then
                    obtainedSpecs[#obtainedSpecs + 1] = sp
                end
            end
            local migratedObtained = VCA.Data.IsObtainedForKeyTier(self.sourceType, self.sourceID, self.diffID,
                0, self.itemID, self.isHighTier)
            if #obtainedSpecs == 0 and not migratedObtained then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText("手动标记已获取")
                GameTooltip:AddLine("只更新当前难度或层级，不计入自动拾取次数。",0.8,0.8,0.8)
                GameTooltip:Show()
                return
            end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(L["SPEC_PICKER_TITLE"], 1, 1, 1)
            for _, sp in ipairs(obtainedSpecs) do
                if self.sourceType == VCA.ContentType.MYTHIC_PLUS then
                    local levels = VCA.Data.GetAllKeyLevelsForSpec(self.sourceType, self.sourceID, self.diffID,
                        sp.specID, self.itemID, self.isHighTier)
                    local klText
                    if #levels > 0 then
                        local parts = {}
                        for _, kl in ipairs(levels) do
                            parts[#parts + 1] = "+" .. kl
                        end
                        klText = " |cff888888(" .. table.concat(parts, ", ") .. ")|r"
                    elseif VCA.Data.IsObtainedBareKey(self.sourceType, self.sourceID, self.diffID, sp.specID,
                        self.itemID) then
                        -- Bare key: obtained at unknown key level (pre-tier data or Mythic 0).
                        klText = " |cff888888(" .. L["UNKNOWN_KEYLEVEL"] .. ")|r"
                    else
                        -- Tiered key with no log entry: set manually via the spec picker.
                        klText = " |cff888888(" .. (self.isHighTier and "≥10" or "<10") .. ")|r"
                    end
                    GameTooltip:AddLine("|T" .. sp.icon .. ":12:12:0:0:64:64:4:60:4:60|t " .. sp.name .. klText, 0.4,
                        1.0, 0.4)
                else
                    GameTooltip:AddLine("|T" .. sp.icon .. ":12:12:0:0:64:64:4:60:4:60|t " .. sp.name, 0.4, 1.0, 0.4)
                end
            end
            if migratedObtained then
                GameTooltip:AddLine(L["OBTAINED_UNKNOWN_SPEC"], 1.0, 0.7, 0.1)
            end
            GameTooltip:Show()
        end)
        row.checkbox:SetScript("OnLeave", function()
            GameTooltip:Hide()
        end)
        row.checkbox:SetScript("OnClick", function(self)
            local kind,id,diff,item,tier = self.sourceType,self.sourceID,self.diffID,self.itemID,self.isHighTier
            local data = VCA.Data
            local src = {sourceType=kind, sourceID=id, difficultyID=diff}
            if self.isObtained then
                local db = _G[VCA.CHAR_DB_NAME]
                local prefix = kind..":"..id..":"..diff..":"
                local specsToClear = {}
                for key in pairs(db.obtained) do
                    if key:sub(1,#prefix)==prefix then
                        local sp,it = key:sub(#prefix+1):match("^(%d+):(%d+)")
                        if tonumber(it)==item then specsToClear[tonumber(sp)] = true end
                    end
                end
                for sp in pairs(specsToClear) do data.ClearItemTier(kind,id,diff,sp,item,tier) end
                local log = data.GetBonusRollLog()
                for i=#log,1,-1 do
                    local e = log[i]
                    if e.manual and not e.archived and e.sourceType==kind and e.sourceID==id and
                        e.difficultyID==diff and e.itemID==item and (data.Tier(e)==tier or data.Tier(e)==nil) then
                        table.remove(log,i)
                    end
                end
            else
                data.PropagateObtainedToAllSpecs(kind,id,diff,item,tier)
                src.keyLevel=type(self.keyLevel)=="number" and self.keyLevel or nil
                data.LogManualObtained(item,0,src,tier,self.itemLink,self.itemLevel)
            end
            VCA.History.Changed()
            Panel.Refresh()
        end)

        -- Dim for context only. Every item can still be starred.
        local specFiltered = specFilterSet and not specFilterSet[item.itemID]
        local dimmed = obtained or specFiltered
        row.frame.dimmed = dimmed
        if dimmed then
            local alpha = specFiltered and .42 or .65
            row.nameLabel:SetAlpha(alpha)
            row.iconButton:SetAlpha(alpha)
        else
            row.nameLabel:SetAlpha(1)
            row.iconButton:SetAlpha(1)
        end

        rowTop = rowTop + ROW_H + 2
    end

    _s.itemScrollChild:SetHeight(math.max(rowTop, 1))

    if #displayItems == 0 then
        -- Show a context-appropriate notice
        local noticeText
        if sourceType == VCA.ContentType.RAID and difficultyID == VCA.Difficulty.RAID_LFR then
            noticeText = L["LFR_NOT_ELIGIBLE"]
        else
            noticeText = L["NO_ITEMS_FOR_SPEC"]
        end
        local noRow = _s.GetOrCreateItemRow(_s.itemRows, _s.itemScrollChild)
        noRow.frame:SetWidth(colW - PADDING)
        noRow.frame:ClearAllPoints()
        noRow.frame:SetPoint("TOPLEFT", _s.itemScrollChild, "TOPLEFT", 0, 0)
        noRow.frame:Show()
        noRow.icon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
        noRow.nameLabel:SetText("|cff888888" .. noticeText .. "|r")
        noRow.nameLabel:SetAlpha(1)
        noRow.iconButton:SetAlpha(0.3)
        noRow.iconBorder:Hide()
        noRow.checkbox:Hide()
        noRow.frame.itemID=nil
        noRow.frame.itemLink=nil
        noRow.selHighlight:Hide()
        noRow.favorite:Hide()
        noRow.detail:SetText("")
        _s.itemScrollChild:SetHeight(ROW_H)
    end

    local view=_s.itemScrollFrame
    view:SetVerticalScroll(math.min(view:GetVerticalScroll(),math.max(0,rowTop-view:GetHeight())))
    UpdateScrollbar()
end

-- ── Populate spec column ───────────────────────────────────────────────────────

local function PopulateSpecColumn(sourceType, sourceID, difficultyID, filterItemIDs)
    _s.HideAllSpecRows()

    local isHighTier
    if sourceType==VCA.ContentType.MYTHIC_PLUS then
        isHighTier=select(2,Panel.DungeonContext(sourceID))
    end

    local rankings
    if filterItemIDs and #filterItemIDs > 0 then
        rankings = VCA.Probability.RankCurrentPlayerSpecsForItems(filterItemIDs, sourceType, sourceID, difficultyID,
            isHighTier)
    else
        rankings = VCA.Probability.RankCurrentPlayerSpecs(sourceType, sourceID, difficultyID, isHighTier)
    end
    local colW = _s.RightColWidth()
    local rowTop = 0

    for _, entry in ipairs(rankings) do
        local row = _s.GetOrCreateSpecRow(_s.specRows, _s.specScrollChild)
        row.frame:SetWidth(colW - PADDING)
        row.frame:ClearAllPoints()
        row.frame:SetPoint("TOPLEFT", _s.specScrollChild, "TOPLEFT", 0, -rowTop)
        row.frame:Show()

        -- Store specID for click selection
        row.frame.specID = entry.specID

        -- Selection highlight
        if _s.selectedSpecIDs[entry.specID] then
            row.selHighlight:SetColorTexture(0.69, 0.28, 0.97, 0.18)
            row.selHighlight:Show()
        else
            row.selHighlight:Hide()
        end

        -- Rank #
        local rankColor = entry.rank == 1 and "|cffffd681" or "|cffaaaac4"
        row.rankLabel:SetText(rankColor .. "#" .. entry.rank .. "|r")

        -- Spec icon
        if entry.specIcon then
            row.icon:SetTexture(entry.specIcon)
        else
            row.icon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
        end

        -- Spec name (left part of nameLabel)
        local nameColor = entry.allObtained and "|cff44ff44" or (entry.noItems and "|cff888888" or "|cffdddddd")
        local warnPrefix =
            (entry.remainingCount == 1) and (CreateAtlasMarkup("Ping_Wheel_Icon_Warning", 14, 14) .. " ") or ""
        row.nameLabel:SetPoint("LEFT", row.icon, "RIGHT", 4, 0)
        row.nameLabel:SetPoint("RIGHT", row.frame, "RIGHT", -90, 0)
        row.nameLabel:SetText(warnPrefix .. nameColor .. (entry.specName or "?") .. "|r")
        if entry.remainingCount == 1 then
            row.warnHitArea.tooltipText = L["REMINDER_WARNING_ONE_ITEM"]
            row.warnHitArea:Show()
        else
            row.warnHitArea:Hide()
        end
        -- Every live pool shows its unclaimed favorites / remaining drops.
        local odds = entry.selectedOdds or 0
        local statsText
        if entry.baseCount == 0 then
            statsText = "|cff888888—|r"
        elseif entry.allObtained then
            statsText = "|cff44ff44" .. L["ALL_OBTAINED"] .. "|r"
        else
            statsText = "|cffb3bad2"..(entry.matchRemainingCount or 0).."/"..entry.remainingCount.."|r"
            if filterItemIDs and #filterItemIDs > 0 then
                local pct = math.floor(odds * 100 + 0.5)
                statsText = statsText.."   |cff88e8d6"..pct.."%|r"
            end
        end
        row.statsLabel:SetText(statsText)
        row.bar:SetWidth(math.max(1,(colW-PADDING)*odds))
        row.bar:SetShown(odds>0)

        rowTop = rowTop + ROW_H + 2
    end

    _s.specScrollChild:SetHeight(math.max(rowTop, 1))
end

-- ── Clear-filter button visibility ────────────────────────────────────────────

local function UpdateClearFilterButton()
    if next(_s.selectedSpecIDs) then
        _s.clearSpecBtn:Show()
    else
        _s.clearSpecBtn:Hide()
    end
end

-- ── Refresh item column ────────────────────────────────────────────────────────
-- Updates the item column when spec selection changes.
-- Updates the loot header to indicate spec filtering.

function Panel.RefreshItemColumn()
    local key,tier
    if Panel.sourceType==VCA.ContentType.MYTHIC_PLUS then
        key,tier=Panel.DungeonContext(Panel.sourceID)
    end
    PopulateItemColumn(Panel.sourceType, Panel.sourceID, Panel.difficultyID,tier,key)
    _s.lootColHeader:SetText(next(_s.selectedSpecIDs) and "|cffc9b5ff专精筛选|r" or "|cffc9b5ff掉落装备|r")
    UpdateClearFilterButton()
end

-- ── Refresh spec column ────────────────────────────────────────────────────────
-- Updates the spec column based on current item selection:
--   * Items selected  → header shows "SPEC FIT" and ranks by intersection
--   * Nothing selected → normal full-pool rankings

function Panel.RefreshSpecColumn()
    local selectedList,total=VCA.Data.FavoriteList(Panel.sourceType,Panel.sourceID,Panel.difficultyID,_s.selectedItemIDs)
    local ratio=#selectedList.."/"..total
    if #selectedList > 0 then
        _s.specColHeader:SetText("|cffffd381收藏 "..ratio.."|r  |cffc9b5ff命中率|r")
        PopulateSpecColumn(Panel.sourceType, Panel.sourceID, Panel.difficultyID, selectedList)
    else
        _s.specColHeader:SetText("|cffc9b5ff专精排名|r  |cffa4a9c0收藏 "..ratio.."|r")
        PopulateSpecColumn(Panel.sourceType, Panel.sourceID, Panel.difficultyID)
    end
    UpdateClearFilterButton()
end
