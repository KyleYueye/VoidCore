-- VoidCore: Panel
-- The side panel frame.  Anchors to the right edge of EncounterJournal and
-- shows context for the currently-viewed boss or dungeon.
--
-- Layout:
--   ┌────────────────────────────────────────────────────┐
--   │  VoidCore                               [X] │  header
--   │  <source name>                                     │
--   │  Raid Boss  •  2 Nebulous Voidcores                │
--   ├─────────────────────┬──────────────────────────────┤  divider
--   │ LOOT                │ SPEC RANKING                 │  column headers
--   │ ┌──┐ [Item name]  □ │ #1 [icon] SpecName  3/8 37% │
--   │ ┌──┐ [Item name]  □ │ #2 [icon] SpecName  5/8 37% │  rows
--   │ ...                 │ ...                          │
--   └─────────────────────┴──────────────────────────────┘
local _, VCA = ...
local L = VCA.L

VCA.Panel = {}
local Panel = VCA.Panel

-- ── Internal state shared with PanelColumns.lua ───────────────────────────────
-- PanelColumns.lua (loaded after this file) accesses these via Panel._s.
-- Never reassign the tables themselves; use wipe() to clear them.
local _s = {}
Panel._s = _s

-- Selection state
_s.selectedItemIDs = {}
local selectedItemIDs = _s.selectedItemIDs -- local alias for this file's closures
_s.selectedSpecIDs = {}
local selectedSpecIDs = _s.selectedSpecIDs -- local alias for this file's closures

-- ── Sizing ────────────────────────────────────────────────────────────────────

local PANEL_WIDTH = 608
local HEADER_H = 64
local COL_HEADER_H = 24
local PADDING = 12
local ROW_H = 39
local ICON_SIZE = 29
local COL_SPLIT = 0.565
local Style=VCA.Style
_s.ROW_H=ROW_H
_s.pendingItems={}

-- ── Main frame ────────────────────────────────────────────────────────────────

local frame = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
Panel.frame = frame

frame:SetWidth(PANEL_WIDTH)
frame:SetFrameStrata("HIGH")
frame:SetClampedToScreen(true)
frame:Hide()

Style.Surface(frame,HEADER_H)

-- ── Anchor helper ─────────────────────────────────────────────────────────────

-- Positions the panel flush against the right edge of EncounterJournal.
-- Safe to call multiple times (ClearAllPoints before re-anchoring).
function Panel.AnchorToEJ()
    local ej = EncounterJournal
    if not ej then
        return
    end
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", ej, "TOPRIGHT", 52, 0)
    frame:SetPoint("BOTTOMLEFT", ej, "BOTTOMRIGHT", 52, 0)
end

-- ── Header widgets ────────────────────────────────────────────────────────────

-- Title
local titleText = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
titleText:SetPoint("TOPLEFT", 18, -16)
titleText:SetText("|cffc6acff虚空核心|r   |cfff4f1ff装备收藏|r")
VCA.History.Attach(frame)

-- X close button (uses the standard Blizzard close button template)
local closeBtn = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
closeBtn:SetPoint("TOPRIGHT", -4, -4)
closeBtn:SetScript("OnClick", function()
    Panel.SetMinimized(true)
    frame:Hide()
end)

-- Source name (boss or dungeon)
local sourceLabel = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
sourceLabel:SetPoint("TOPLEFT", 18, -39)
sourceLabel:SetPoint("TOPRIGHT", -40, -39)
sourceLabel:SetJustifyH("LEFT")
sourceLabel:SetWordWrap(false)
sourceLabel:SetText("")
Panel.sourceLabel = sourceLabel

-- Horizontal divider
local divider = frame:CreateTexture(nil, "ARTWORK")
divider:SetColorTexture(.52,.43,.84,.35)
divider:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -HEADER_H)
divider:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -16, -HEADER_H)
divider:SetHeight(1)

-- ── Content area ─────────────────────────────────────────────────────────────
-- Two side-by-side columns below the divider.

local contentArea = CreateFrame("Frame", nil, frame)
contentArea:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -(HEADER_H + 1))
contentArea:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 11)
Panel.contentArea = contentArea

-- ── Column widths ─────────────────────────────────────────────────────────────

-- Recomputed each Refresh so dynamic resizing (future) is easy.
local function ContentWidth()
    return frame:GetWidth() - PADDING * 2
end

local function LeftColWidth()
    return math.floor(ContentWidth() * COL_SPLIT)
end

local function RightColWidth()
    return ContentWidth() - LeftColWidth() - 1 -- 1px for the vertical separator
end

_s.LeftColWidth = LeftColWidth
_s.RightColWidth = RightColWidth

-- ── Column header labels ──────────────────────────────────────────────────────

local lootColHeader = contentArea:CreateFontString(nil, "OVERLAY", "GameFontNormal")
lootColHeader:SetPoint("TOPLEFT", contentArea, "TOPLEFT", PADDING, -6)
lootColHeader:SetJustifyH("LEFT")
lootColHeader:SetText("|cffb048f8LOOT|r")

-- X button to clear all spec selections (near the center divider in loot column header)
local clearSpecBtn = CreateFrame("Button", nil, contentArea)
clearSpecBtn:SetSize(14, 14)
clearSpecBtn:SetNormalFontObject("GameFontNormal")
clearSpecBtn:SetText("|cffbbacf5×|r")
clearSpecBtn:SetScript("OnClick", function()
    wipe(selectedSpecIDs)
    Panel.RefreshSpecColumn()
    Panel.RefreshItemColumn()
end)
clearSpecBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("取消专精筛选，保留收藏")
    GameTooltip:Show()
end)
clearSpecBtn:SetScript("OnLeave", function()
    GameTooltip:Hide()
end)
clearSpecBtn:Hide()

-- Use only the current run's key, and only for its own dungeon.
-- Outside a run browse the high-tier pool, with Mythic journal gear and
-- no invented key number in tooltips or manual history.
function Panel.DungeonContext(instanceID)
    local src=VCA.Detection.GetActiveSource()
    if src and src.sourceType==VCA.ContentType.MYTHIC_PLUS and src.sourceID==instanceID
        and type(src.keyLevel)=="number" and src.keyLevel>0 then
        return src.keyLevel,src.keyLevel>=10
    end
    return nil,true
end
local specColHeader = contentArea:CreateFontString(nil, "OVERLAY", "GameFontNormal")
specColHeader:SetJustifyH("LEFT")
specColHeader:SetText("|cffb048f8" .. L["COL_SPEC_RANKING"] .. "|r")

-- Filter the current list without deleting any favorites.
local clearItemBtn=Style.Button(contentArea)
clearItemBtn:SetSize(82,20)
clearItemBtn:SetText("只看收藏")
clearItemBtn:SetScript("OnClick",function()
    _s.onlyFavorites=not _s.onlyFavorites
    _s.itemScrollFrame:SetVerticalScroll(0)
    Panel.RefreshItemColumn()
end)
clearItemBtn:Hide()

local lootSpecLabel = contentArea:CreateFontString(nil, "OVERLAY", "GameFontNormal")
lootSpecLabel:SetJustifyH("RIGHT")
lootSpecLabel:SetText("")

-- ── Voidcache icon button (spec column header, right of loot spec label) ──────
-- EJ difficulty → SetItemByID item-context argument
local _raidDiffToContext = {
    [VCA.Difficulty.RAID_NORMAL] = 3,
    [VCA.Difficulty.RAID_LFR] = 4,
    [VCA.Difficulty.RAID_HEROIC] = 5,
    [VCA.Difficulty.RAID_MYTHIC] = 6
}
-- Currently displayed voidcache item ID; kept in sync by Refresh / ClearContext.
local _currentVoidcacheID = nil

local voidcacheIconBtn = CreateFrame("Button", nil, contentArea)
voidcacheIconBtn:SetSize(16, 16)
voidcacheIconBtn:Hide()

local voidcacheIconTex = voidcacheIconBtn:CreateTexture(nil, "ARTWORK")
voidcacheIconTex:SetAllPoints(voidcacheIconBtn)
voidcacheIconTex:SetTexCoord(0.08, 0.92, 0.08, 0.92)

local voidcacheIconHL = voidcacheIconBtn:CreateTexture(nil, "HIGHLIGHT")
voidcacheIconHL:SetAllPoints(voidcacheIconBtn)
voidcacheIconHL:SetColorTexture(1, 1, 1, 0.25)

local function ShowVoidcacheTooltip(owner)
    if not _currentVoidcacheID then
        return
    end
    GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
    if Panel.sourceType == VCA.ContentType.MYTHIC_PLUS then
        local key=Panel.DungeonContext(Panel.sourceID)
        if key then GameTooltip:SetItemByID(_currentVoidcacheID,nil,16,key)
        else GameTooltip:SetItemByID(_currentVoidcacheID) end
    elseif Panel.sourceType == VCA.ContentType.RAID then
        local ctx = _raidDiffToContext[Panel.difficultyID]
        if ctx then
            GameTooltip:SetItemByID(_currentVoidcacheID, nil, ctx)
        else
            GameTooltip:SetItemByID(_currentVoidcacheID)
        end
    end
    GameTooltip:Show()
end

voidcacheIconBtn:SetScript("OnEnter", function(self)
    ShowVoidcacheTooltip(self)
end)
voidcacheIconBtn:SetScript("OnLeave", function()
    GameTooltip:Hide()
end)

-- Vertical separator between columns
local colSep = contentArea:CreateTexture(nil, "ARTWORK")

-- Expose column header widgets for PanelColumns.lua
_s.lootColHeader = lootColHeader
_s.clearSpecBtn = clearSpecBtn
_s.specColHeader = specColHeader
_s.clearItemBtn = clearItemBtn
colSep:SetColorTexture(0.55, 0.42, 0.89, 0.3)
colSep:SetWidth(1)

-- Horizontal rule below column headers
local colHeaderRule = contentArea:CreateTexture(nil, "ARTWORK")
colHeaderRule:SetColorTexture(0.4, 0.4, 0.4, 0.3)
colHeaderRule:SetPoint("TOPLEFT", contentArea, "TOPLEFT", PADDING, -(COL_HEADER_H + 2))
colHeaderRule:SetPoint("TOPRIGHT", contentArea, "TOPRIGHT", -PADDING, -(COL_HEADER_H + 2))
colHeaderRule:SetHeight(1)

-- ── Item quality color escape sequence ───────────────────────────────────────
-- Uses |cnIQn: syntax (added in 11.1.5).

local function QualityColor(quality)
    return "|cnIQ" .. (quality or 1) .. ":"
end

_s.QualityColor = QualityColor

-- Tracks the current EJ loot filter so it can be temporarily cleared and
-- restored without depending on a non-existent getter API.
local _ejFilterClassID = 0
local _ejFilterSpecID = 0
hooksecurefunc("EJ_SetLootFilter", function(classID, specID)
    if VCA.LootPool._reentryGuard then
        return
    end
    _ejFilterClassID = classID or 0
    _ejFilterSpecID = specID or 0
end)

-- Returns the item link for a raid item directly from the EJ so the tooltip
-- shows the correct difficulty item level. Temporarily clears the loot filter
-- so all items are visible regardless of the current spec filter, then restores
-- the filter to the player's loot spec.
--
-- _ejFilterClassID/_ejFilterSpecID track explicit EJ_SetLootFilter calls.
-- Blizzard sets the EJ filter internally when the journal opens without calling
-- EJ_SetLootFilter, so those values start at 0/0. When they are 0/0 we seed
-- the restore target from the player's actual class and loot spec so we don't
-- accidentally leave the EJ showing "All Specializations".
local function GetRaidEJItemLink(itemID)
    if not C_EncounterJournal or not C_EncounterJournal.GetLootInfoByIndex then
        return nil
    end
    local savedClass = _ejFilterClassID
    local savedSpec = _ejFilterSpecID
    if savedClass == 0 and savedSpec == 0 then
        savedClass = VCA.SpecInfo.GetPlayerClassID() or 0
        savedSpec = VCA.SpecInfo.GetEffectiveLootSpecID() or 0
    end
    VCA.LootPool._reentryGuard = true
    EJ_SetLootFilter(0, 0)
    local numLoot = EJ_GetNumLoot and EJ_GetNumLoot() or 0
    local result = nil
    for i = 1, numLoot do
        local info = C_EncounterJournal.GetLootInfoByIndex(i)
        if info and info.itemID == itemID and info.link and info.link ~= "" then
            result = info.link
            break
        end
    end
    -- Update tracking before restoring so the next call remembers the spec.
    _ejFilterClassID = savedClass
    _ejFilterSpecID = savedSpec
    EJ_SetLootFilter(savedClass, savedSpec)
    VCA.LootPool._reentryGuard = false
    return result
end

-- Builds a raid item link showing the correct Voidcore reward track and ilvl.
-- Keeps linkLevel (f[10]) for correct ilvl; clears specID (f[11]) which suppresses
-- the "Upgrade Level" display when set.
local function BuildRaidTooltipLink(itemLink, difficultyID)
    if VCA.SeasonData.live then return nil end
    local info = VCA.RaidVoidcoreTooltip[difficultyID]
    if not info or not itemLink or itemLink == "" then
        return nil
    end

    local itemString = itemLink:match("item[%-?%d:]+")
    if not itemString then
        return nil
    end

    local fields = {}
    for field in (itemString .. ":"):gmatch("([^:]*):") do
        fields[#fields + 1] = field
    end
    while #fields < 14 do
        fields[#fields + 1] = ""
    end

    local numBonuses = tonumber(fields[14]) or 0
    local itemID = tonumber(fields[2])
    local isSpecial = VCA.RaidTooltipExtraBonusItems and VCA.RaidTooltipExtraBonusItems[itemID]

    -- Check for encounter-specific bonus override (keyed by difficulty + encounterID).
    local encounterBonus = VCA.RaidEncounterTooltipBonus and VCA.RaidEncounterTooltipBonus[difficultyID] and
                               VCA.RaidEncounterTooltipBonus[difficultyID][Panel.sourceID]

    fields[11] = "" -- clear loot specID; its presence suppresses the track label
    fields[13] = info.ctx

    -- Build new bonus list: [tag?, 13708 if special+non-mythic, track]
    local newBonuses = {}
    if encounterBonus then
        newBonuses = encounterBonus
    elseif isSpecial and difficultyID == VCA.Difficulty.RAID_MYTHIC then
        -- Special items on Mythic use 3524 (original Mythic tag) instead of 13335.
        newBonuses = {"3524", tostring(info.bonus)}
    else
        if info.tag then
            newBonuses[#newBonuses + 1] = tostring(info.tag)
        end
        if isSpecial then
            newBonuses[#newBonuses + 1] = "13708"
        end
        newBonuses[#newBonuses + 1] = tostring(info.bonus)
    end

    for _ = 1, numBonuses do
        table.remove(fields, 15)
    end
    fields[14] = tostring(#newBonuses)
    for i, b in ipairs(newBonuses) do
        table.insert(fields, 14 + i, b)
    end

    -- Zero numModifiers so source modifier data cannot override the injected rank.
    local numModsPos = 15 + #newBonuses
    if fields[numModsPos] then
        fields[numModsPos] = "0"
    end

    return table.concat(fields, ":")
end

-- ── Tooltip: obtained-spec lines ───────────────────────────────────────────
-- Appends "Obtained as:" spec lines to whatever tooltip is currently open.
-- Called before every GameTooltip:Show() on item icon hover.
local function AppendObtainedSpecLines(rf)
    local specs = rf.checkbox and rf.checkbox.specs
    if not specs or #specs == 0 then
        return
    end
    if not (Panel.sourceType and Panel.sourceID and Panel.difficultyID) then
        return
    end
    local itemID = rf.itemID
    if not itemID then
        return
    end

    local obtainedSpecs = {}
    for _, sp in ipairs(specs) do
        if VCA.Data.IsObtainedForKeyTier(Panel.sourceType, Panel.sourceID, Panel.difficultyID, sp.specID, itemID, rf.checkbox.isHighTier) then
            obtainedSpecs[#obtainedSpecs + 1] = sp
        end
    end
    local migratedObtained = VCA.Data.IsObtainedForKeyTier(Panel.sourceType, Panel.sourceID, Panel.difficultyID, 0, itemID, rf.checkbox.isHighTier)
    if #obtainedSpecs == 0 and not migratedObtained then
        return
    end

    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(L["SPEC_PICKER_TITLE"], 1, 1, 1)
    for _, sp in ipairs(obtainedSpecs) do
        GameTooltip:AddLine("|T" .. sp.icon .. ":12:12:0:0:64:64:4:60:4:60|t " .. sp.name, 0.4, 1.0, 0.4)
    end
    if migratedObtained then
        GameTooltip:AddLine(L["OBTAINED_UNKNOWN_SPEC"], 1.0, 0.7, 0.1)
    end
end

-- ── Row pool helpers ──────────────────────────────────────────────────────────
-- We maintain two pools of recycled row frames so we never create more widgets
-- than necessary.
-- itemRows and specRows are exposed in Panel._s so PanelColumns.lua can
-- pass them to GetOrCreateItemRow / GetOrCreateSpecRow.
_s.itemRows = {}
local itemRows = _s.itemRows
_s.specRows = {}
local specRows = _s.specRows

local function GetOrCreateItemRow(pool, parent)
    for _, row in ipairs(pool) do
        if not row.frame:IsShown() then
            return row
        end
    end
    -- Create a new row.  Use Button so WoW always delivers mouse events even
    -- when nested inside a ScrollFrame, where plain Frame hit-testing can be
    -- unreliable.
    local rowFrame = CreateFrame("Button", nil, parent)
    rowFrame:SetHeight(ROW_H)
    Style.Row(rowFrame,#pool+1)
    rowFrame:RegisterForClicks("LeftButtonUp")

    -- Flash texture (used for detection highlight)
    local flash = rowFrame:CreateTexture(nil, "BORDER")
    flash:SetAllPoints(rowFrame)
    flash:SetColorTexture(0, 1, 0, 0)

    -- Selection highlight (golden tint when the user clicks the row)
    local selHighlight = rowFrame:CreateTexture(nil, "BACKGROUND")
    selHighlight:SetAllPoints(rowFrame)
    selHighlight:SetColorTexture(1, 0.75, 0, 0)
    selHighlight:Hide()

    -- Icon housed in its own Button so the tooltip fires only on icon hover.
    local iconButton = CreateFrame("Button", nil, rowFrame)
    iconButton:SetSize(ICON_SIZE, ICON_SIZE)
    iconButton:SetPoint("LEFT", rowFrame, "LEFT", 5, 0)

    local icon = iconButton:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints(iconButton)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92) -- trim default icon border

    local iconBorder = iconButton:CreateTexture(nil, "OVERLAY")
    iconBorder:SetTexture("Interface/Common/WhiteIconFrame")
    iconBorder:SetAllPoints(iconButton)
    iconBorder:Hide()

    local nameLabel = rowFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    nameLabel:SetJustifyH("LEFT")
    nameLabel:SetPoint("LEFT", iconButton, "RIGHT", 8, 7)
    nameLabel:SetPoint("RIGHT", rowFrame, "RIGHT", -57, 7)
    nameLabel:SetWordWrap(false)
    local detail=rowFrame:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    detail:SetPoint("LEFT",iconButton,"RIGHT",8,-9)
    detail:SetPoint("RIGHT",rowFrame,"RIGHT",-57,-9)
    detail:SetJustifyH("LEFT")
    detail:SetWordWrap(false)
    local fav=CreateFrame("Button",nil,rowFrame)
    fav:SetSize(26,31)
    fav:SetPoint("RIGHT",rowFrame,"RIGHT",-26,0)
    local star=Style.Star(fav,19)
    star:SetPoint("CENTER")
    fav:SetScript("OnEnter",function(self)
        GameTooltip:SetOwner(self,"ANCHOR_RIGHT")
        GameTooltip:SetText(selectedItemIDs[rowFrame.itemID] and "取消收藏" or "收藏装备")
        GameTooltip:AddLine("可同时收藏同部位的多件装备。",.78,.8,.96)
        GameTooltip:Show()
    end)
    fav:SetScript("OnLeave",function() GameTooltip:Hide() end)

    -- Loot icon button — replaces the CheckButton so we can use a bag icon.
    -- SetChecked / GetChecked shims keep PanelColumns.lua compatible.
    local checkbox = CreateFrame("Button", nil, rowFrame)
    rowFrame.checkbox=checkbox
    checkbox:SetSize(16, 16)
    checkbox:SetPoint("RIGHT", rowFrame, "RIGHT", -6, 0)

    local checkboxTex = checkbox:CreateTexture(nil, "ARTWORK")
    checkboxTex:SetAllPoints(checkbox)
    checkboxTex:SetTexture("Interface\\Icons\\inv_misc_bag_07")
    checkboxTex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    checkbox.tex = checkboxTex

    local checkboxHL = checkbox:CreateTexture(nil, "HIGHLIGHT")
    checkboxHL:SetAllPoints(checkbox)
    checkboxHL:SetColorTexture(1, 1, 1, 0.3)

    checkbox._obtained = false
    function checkbox:SetChecked(v)
        self._obtained = v
        if v == "migrated" then
            -- Amber: obtained but spec unknown (migrated from pre-spec save data).
            self.tex:SetVertexColor(1.0, 0.7, 0.1)
            self.tex:SetAlpha(1)
        elseif v then
            -- Green: obtained with a known spec.
            self.tex:SetVertexColor(0.4, 1.0, 0.4)
            self.tex:SetAlpha(1)
        else
            self.tex:SetVertexColor(1, 1, 1)
            self.tex:SetAlpha(0.30)
        end
    end
    function checkbox:GetChecked()
        return self._obtained
    end
    checkbox:SetChecked(false)

    -- Tooltip on icon hover only
    iconButton:SetScript("OnEnter", function(self)
        local rf = self:GetParent()
        local link = rf.itemLink
        local id = rf.itemID
        if not (link or id) then
            return
        end

        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")

        if not VCA.SeasonData.live and link and link~="" and Panel.sourceType==VCA.ContentType.RAID then
            local modified=BuildRaidTooltipLink(link,Panel.difficultyID)
            if modified then
                local ok = pcall(GameTooltip.SetHyperlink, GameTooltip, modified)
                if ok and GameTooltip:NumLines() and GameTooltip:NumLines() > 0 then
                    AppendObtainedSpecLines(rf)
                    GameTooltip:Show()
                    return
                end
                GameTooltip:ClearLines()
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            end
        end

        if link and link ~= "" then
            GameTooltip:SetHyperlink(link)
        elseif id then
            GameTooltip:SetItemByID(id)
        end
        AppendObtainedSpecLines(rf)
        GameTooltip:Show()
    end)
    iconButton:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    local row = {
        frame = rowFrame,
        flash = flash,
        selHighlight = selHighlight,
        iconButton = iconButton,
        icon = icon,
        iconBorder = iconBorder,
        nameLabel = nameLabel,
        checkbox = checkbox, favorite=fav, star=star, detail=detail
    }

    local function toggle()
        local id=rowFrame.itemID
        if not id then return end
        GameTooltip:Hide()
        selectedItemIDs[id]=not selectedItemIDs[id] or nil
        Panel.SaveItemSelections()
        Panel.RefreshSpecColumn()
        Panel.RefreshItemColumn()
    end
    rowFrame:SetScript("OnClick",toggle)
    fav:SetScript("OnClick",toggle)
    iconButton:SetScript("OnClick",function()
        if rowFrame.itemLink and rowFrame.itemLink~="" and HandleModifiedItemClick
            and HandleModifiedItemClick(rowFrame.itemLink) then return end
        toggle()
    end)

    pool[#pool + 1] = row
    return row
end

_s.GetOrCreateItemRow = GetOrCreateItemRow

local function GetOrCreateSpecRow(pool, parent)
    for _, row in ipairs(pool) do
        if not row.frame:IsShown() then
            return row
        end
    end
    local rowFrame = CreateFrame("Button", nil, parent)
    rowFrame:SetHeight(ROW_H)
    Style.Row(rowFrame,#pool+1)
    local bar=rowFrame:CreateTexture(nil,"BORDER")
    bar:SetPoint("BOTTOMLEFT",rowFrame,"BOTTOMLEFT",0,0)
    bar:SetHeight(2)
    bar:SetColorTexture(.39,.86,.79,.88)
    bar:Hide()
    rowFrame:RegisterForClicks("LeftButtonUp")

    -- Selection highlight (purple tint when spec is selected)
    local selHighlight = rowFrame:CreateTexture(nil, "BACKGROUND")
    selHighlight:SetAllPoints(rowFrame)
    selHighlight:SetColorTexture(0.69, 0.28, 0.97, 0)
    selHighlight:Hide()

    local rankLabel = rowFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    rankLabel:SetJustifyH("RIGHT")
    rankLabel:SetWidth(24)
    rankLabel:SetPoint("LEFT", rowFrame, "LEFT", 0, 0)

    local icon = rowFrame:CreateTexture(nil, "ARTWORK")
    icon:SetSize(21,21)
    icon:SetPoint("LEFT", rankLabel, "RIGHT", 3, 0)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    local nameLabel = rowFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    nameLabel:SetJustifyH("LEFT")
    nameLabel:SetPoint("LEFT", icon, "RIGHT", 4, 0)
    nameLabel:SetPoint("RIGHT", rowFrame, "RIGHT", 0, 0)
    nameLabel:SetWordWrap(false)

    -- Invisible hit-area for the warning icon (shown only when remainingCount == 1)
    local warnHitArea = CreateFrame("Button", nil, rowFrame)
    warnHitArea:SetSize(18, ROW_H)
    warnHitArea:SetPoint("LEFT", icon, "RIGHT", 4, 0)
    warnHitArea:SetFrameLevel(rowFrame:GetFrameLevel() + 2)
    warnHitArea:EnableMouse(true)
    warnHitArea:SetScript("OnEnter", function(self)
        if self.tooltipText then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(self.tooltipText, 1, 1, 1, 1, true)
            GameTooltip:Show()
        end
    end)
    warnHitArea:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    warnHitArea:Hide()

    local statsLabel = rowFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    statsLabel:SetJustifyH("RIGHT")
    statsLabel:SetPoint("RIGHT", rowFrame, "RIGHT", 0, 0)

    -- Spec selection click (single-select: selecting a new spec deselects the previous one)
    rowFrame:SetScript("OnClick", function(self, btn)
        local specID = self.specID
        if not specID then
            return
        end
        local wasSelected = selectedSpecIDs[specID]
        wipe(selectedSpecIDs)
        if not wasSelected then
            selectedSpecIDs[specID] = true
        end
        -- Update spec highlight visuals
        for _, r in ipairs(pool) do
            if r.frame:IsShown() and r.frame.specID then
                if selectedSpecIDs[r.frame.specID] then
                    r.selHighlight:SetColorTexture(0.69, 0.28, 0.97, 0.18)
                    r.selHighlight:Show()
                else
                    r.selHighlight:Hide()
                end
            end
        end
        Panel.RefreshItemColumn()
    end)

    local row = {
        frame = rowFrame, bar=bar,
        selHighlight = selHighlight,
        rankLabel = rankLabel,
        icon = icon,
        nameLabel = nameLabel,
        statsLabel = statsLabel,
        warnHitArea = warnHitArea
    }
    pool[#pool + 1] = row
    return row
end

-- ── Row hide helpers ──────────────────────────────────────────────────────────

_s.GetOrCreateSpecRow = GetOrCreateSpecRow

local function HideAllItemRows()
    for _, row in ipairs(itemRows) do
        row.frame:Hide()
    end
end

local function HideAllSpecRows()
    for _, row in ipairs(specRows) do
        row.frame:Hide()
    end
end

_s.HideAllItemRows = HideAllItemRows
_s.HideAllSpecRows = HideAllSpecRows

-- ── Slot sort order ───────────────────────────────────────────────────────────
-- Maps INVTYPE_* equip-location strings to a numeric sort priority so the item
-- list reads like the character sheet: head first, trinkets last.
-- Finger/Ring and all weapon sub-types are collapsed into single categories.

local SLOT_SORT_ORDER = {
    -- Synthesis tokens (tier set tokens, Nullcores, etc.) have no equip slot;
    -- sort them first to match EJ ordering.
    INVTYPE_NON_EQUIP_IGNORE = 0,
    INVTYPE_HEAD = 1,
    INVTYPE_NECK = 2,
    INVTYPE_SHOULDER = 3,
    INVTYPE_CLOAK = 4,
    INVTYPE_CHEST = 5,
    INVTYPE_ROBE = 5,
    INVTYPE_WRIST = 6,
    INVTYPE_HAND = 7,
    INVTYPE_WAIST = 8,
    INVTYPE_LEGS = 9,
    INVTYPE_FEET = 10,
    INVTYPE_FINGER = 11,
    -- All weapon / off-hand types grouped together
    INVTYPE_WEAPON = 12,
    INVTYPE_2HWEAPON = 12,
    INVTYPE_WEAPONMAINHAND = 12,
    INVTYPE_WEAPONOFFHAND = 12,
    INVTYPE_HOLDABLE = 12,
    INVTYPE_SHIELD = 12,
    INVTYPE_RANGED = 12,
    INVTYPE_RANGEDRIGHT = 12,
    -- Trinkets last
    INVTYPE_TRINKET = 13
}

local function GetSlotSortOrder(itemID)
    if not itemID then
        return 99
    end
    local _, _, _, equipLoc = C_Item.GetItemInfoInstant(itemID)
    if not equipLoc or equipLoc == "" then
        return 99
    end
    return SLOT_SORT_ORDER[equipLoc] or 99
end

_s.GetSlotSortOrder = GetSlotSortOrder

-- ── Populate item column ──────────────────────────────────────────────────────

local itemScrollChild = CreateFrame("Frame", nil, contentArea)
local itemScrollFrame = CreateFrame("ScrollFrame", nil, contentArea)
itemScrollFrame:SetScrollChild(itemScrollChild)

-- Mouse wheel scrolling
itemScrollFrame:EnableMouseWheel(true)
itemScrollFrame:SetScript("OnMouseWheel", function(self, delta)
    local current = self:GetVerticalScroll()
    local maxScroll = math.max(0, itemScrollChild:GetHeight() - self:GetHeight())
    local step = ROW_H * 3
    local newScroll = math.max(0, math.min(maxScroll, current - delta * step))
    self:SetVerticalScroll(newScroll)
end)

-- Thin scrollbar track + thumb
local scrollTrack = itemScrollFrame:CreateTexture(nil, "BACKGROUND")
scrollTrack:SetWidth(4)
scrollTrack:SetColorTexture(0.1, 0.1, 0.1, 0.4)
scrollTrack:SetPoint("TOPRIGHT", itemScrollFrame, "TOPRIGHT", 5, 0)
scrollTrack:SetPoint("BOTTOMRIGHT", itemScrollFrame, "BOTTOMRIGHT", 5, 0)
scrollTrack:Hide()

local scrollThumb = itemScrollFrame:CreateTexture(nil, "OVERLAY")
scrollThumb:SetWidth(4)
scrollThumb:SetColorTexture(0.64, 0.54, 1, 0.8)
scrollThumb:Hide()

-- Expose scroll frame widgets and scrollbar for PanelColumns.lua
_s.itemScrollChild = itemScrollChild
_s.itemScrollFrame = itemScrollFrame
_s.scrollTrack = scrollTrack
_s.scrollThumb = scrollThumb

-- UpdateScrollbar is defined in PanelColumns.lua (loaded after this file).
-- The hook body runs at game time when PanelColumns.lua is already loaded.
itemScrollFrame:HookScript("OnMouseWheel", function()
    Panel.UpdateScrollbar()
end)

-- ── Populate spec column ──────────────────────────────────────────────────────

local specScrollChild = CreateFrame("Frame", nil, contentArea)
local specScrollFrame = CreateFrame("ScrollFrame", nil, contentArea)
specScrollFrame:SetScrollChild(specScrollChild)

_s.specScrollChild = specScrollChild
_s.specScrollFrame = specScrollFrame
-- ── Layout pass ───────────────────────────────────────────────────────────────
-- Recalculates all column/scroll frame positions.  Called on Refresh and on
-- frame resize (if we ever make it resizable).

local function DoLayout()
    local contentH = contentArea:GetHeight() - COL_HEADER_H - 10
    local leftW = LeftColWidth()
    local rightW = RightColWidth()
    local splitX = PADDING + leftW

    -- Column separator
    colSep:ClearAllPoints()
    colSep:SetPoint("TOP", contentArea, "TOPLEFT", splitX, -2)
    colSep:SetPoint("BOTTOM", contentArea, "BOTTOMLEFT", splitX, 2)

    -- Clear-spec-selection button (near center divider, inside loot column)
    clearSpecBtn:ClearAllPoints()
    clearSpecBtn:SetPoint("RIGHT", contentArea, "TOPLEFT", splitX - 4, -6 - (COL_HEADER_H / 2) + 4)

    -- Spec column header position (left col header is already anchored)
    specColHeader:ClearAllPoints()
    specColHeader:SetPoint("TOPLEFT", contentArea, "TOPLEFT", splitX + PADDING, -6)

    -- Toggle favorites only
    clearItemBtn:ClearAllPoints()
    clearItemBtn:SetPoint("RIGHT",contentArea,"TOPLEFT",splitX-25,-13)

    -- Voidcache icon (at the far right of the spec column header row)
    voidcacheIconBtn:ClearAllPoints()
    voidcacheIconBtn:SetPoint("RIGHT", contentArea, "TOPRIGHT", -PADDING, -6 - (COL_HEADER_H / 2) + 4)

    -- Loot spec label (right-aligned, to the left of the voidcache icon)
    lootSpecLabel:ClearAllPoints()
    lootSpecLabel:SetPoint("RIGHT", voidcacheIconBtn, "LEFT", -4, 0)

    -- Item scroll frame
    itemScrollFrame:ClearAllPoints()
    itemScrollFrame:SetPoint("TOPLEFT", contentArea, "TOPLEFT", PADDING, -(COL_HEADER_H + 8))
    itemScrollFrame:SetPoint("BOTTOMLEFT", contentArea, "BOTTOMLEFT", PADDING, 4)
    itemScrollFrame:SetWidth(leftW - PADDING)

    itemScrollChild:SetWidth(leftW - PADDING)

    -- Spec scroll frame
    specScrollFrame:ClearAllPoints()
    specScrollFrame:SetPoint("TOPLEFT", contentArea, "TOPLEFT", splitX + PADDING, -(COL_HEADER_H + 8))
    specScrollFrame:SetPoint("BOTTOMRIGHT", contentArea, "BOTTOMRIGHT", -PADDING, 4)
    specScrollFrame:SetWidth(rightW - PADDING)

    specScrollChild:SetWidth(rightW - PADDING)
end

-- ── Context update ────────────────────────────────────────────────────────────

-- Persist the current item selection to the char DB.
function Panel.SaveItemSelections()
    if Panel.sourceType and Panel.sourceID and Panel.difficultyID then
        VCA.Data.SaveSelectedItems(Panel.sourceType, Panel.sourceID, Panel.difficultyID, selectedItemIDs)
    end
end

-- Reload in-memory selectedItemIDs from the DB for the current context.
-- Call this whenever an external system (e.g. slot-drawer) modifies the DB
-- directly so the Panel does not overwrite those changes on the next SetContext.
function Panel.ReloadItemSelections()
    if not (Panel.sourceType and Panel.sourceID and Panel.difficultyID) then
        return
    end
    wipe(selectedItemIDs)
    local saved = VCA.Data.GetSelectedItems(Panel.sourceType, Panel.sourceID, Panel.difficultyID)
    for id in pairs(saved) do
        selectedItemIDs[id] = true
    end
end

function Panel.SetContext(sourceType, sourceID, difficultyID, sourceName, isRaid)
    if Panel.sourceType~=sourceType or Panel.sourceID~=sourceID or Panel.difficultyID~=difficultyID then
        _s.onlyFavorites=false
        itemScrollFrame:SetVerticalScroll(0)
    end

    -- Restore saved item selection for this source (spec selection is transient).
    wipe(selectedItemIDs)
    wipe(selectedSpecIDs)
    local saved = VCA.Data.GetSelectedItems(sourceType, sourceID, difficultyID)
    for id in pairs(saved) do
        selectedItemIDs[id] = true
    end
    HideAllItemRows()
    HideAllSpecRows()

    Panel.sourceType = sourceType
    Panel.sourceID = sourceID
    Panel.difficultyID = difficultyID

    VCA.Detection.SetActiveSource(sourceType, sourceID, difficultyID)

    sourceLabel:SetText(sourceName or "")
    Panel.isRaid = isRaid

    Panel.Refresh()
end

function Panel.ClearContext()
    _s.onlyFavorites=false
    wipe(_s.pendingItems)

    VCA.Detection.ClearActiveSource()

    wipe(selectedItemIDs)
    wipe(selectedSpecIDs)
    HideAllItemRows()
    HideAllSpecRows()

    Panel.sourceType = nil
    Panel.sourceID = nil
    Panel.difficultyID = nil
    Panel.isRaid = nil

    sourceLabel:SetText("")
    lootSpecLabel:SetText("")
    _currentVoidcacheID = nil
    voidcacheIconBtn:Hide()
    lootColHeader:SetText("|cffb048f8" .. L["COL_LOOT"] .. "|r")
    specColHeader:SetText("|cffb048f8" .. L["COL_SPEC_RANKING"] .. "|r")
    clearSpecBtn:Hide()
    clearItemBtn:Hide()
end

-- ── Refresh ───────────────────────────────────────────────────────────────────

function Panel.Refresh()
    if not frame:IsShown() then
        return
    end
    if not Panel.sourceID then
        return
    end

    -- Update loot spec label
    local lootSpecID = VCA.SpecInfo.GetEffectiveLootSpecID()
    if lootSpecID and lootSpecID > 0 then
        local _, name, _, icon = GetSpecializationInfoByID(lootSpecID)
        if name then
            lootSpecLabel:SetText("|cffabb4cf拾取  |r|cfff0edff" .. name .. "|r")
        else
            lootSpecLabel:SetText("")
        end
    else
        lootSpecLabel:SetText("")
    end

    -- Update voidcache icon
    local newVoidcacheID
    if Panel.sourceType == VCA.ContentType.MYTHIC_PLUS then
        newVoidcacheID = VCA.DungeonVoidcacheIDs and VCA.DungeonVoidcacheIDs[Panel.sourceID]
    elseif Panel.sourceType == VCA.ContentType.RAID then
        newVoidcacheID = VCA.RaidEncounterCacheIDs and VCA.RaidEncounterCacheIDs[Panel.sourceID]
    end
    _currentVoidcacheID = newVoidcacheID
    if newVoidcacheID then
        local texture = select(10, C_Item.GetItemInfo(newVoidcacheID))
        if texture then
            voidcacheIconTex:SetTexture(texture)
            voidcacheIconBtn:Show()
        else
            voidcacheIconBtn:Hide()
        end
    else
        voidcacheIconBtn:Hide()
    end

    DoLayout()
    Panel.RefreshItemColumn()
    Panel.RefreshSpecColumn()
end

-- ── Detection callback ────────────────────────────────────────────────────────
-- Wired to Detection module: flash the detected item row green, print to chat.

VCA.Detection.SetOnItemDetectedCallback(function(itemID, source)
    -- Chat message
    local itemName = C_Item.GetItemNameByID(itemID) or tostring(itemID)
    local sd = VCA.SeasonData or {}
    local names = source.sourceType == "RAID" and sd.raidEncounterCacheNames or sd.dungeonVoidcacheNames
    local location = (names and names[source.sourceID]) or ""
    local tier = source.keyLevel and (" +"..source.keyLevel) or
        ({[14]=" 普通",[15]=" 英雄",[16]=" 史诗"})[source.difficultyID] or ""
    print("|cffbf8cff虚空核心|r "..location..tier.."  "..(source.itemLink or itemName)..
        (source.wanted and "  |cffffd374收藏命中|r" or "")..(source.poolReset and "  |cff91dfbf掉落池已重置|r" or ""))
    -- Flash the item row if panel is open for this source
    if Panel.sourceID == source.sourceID and Panel.sourceType == source.sourceType and Panel.difficultyID ==
        source.difficultyID then
        for _, row in ipairs(itemRows) do
            if row.checkbox.itemID == itemID and row.frame:IsShown() then
                row.flash:SetColorTexture(0, 1, 0, 0.35)
                -- Fade out over ~1.5 s using OnUpdate
                local age = 0
                row.frame:SetScript("OnUpdate", function(self, elapsed)
                    age = age + elapsed
                    local alpha = math.max(0, 0.35 - age * 0.23)
                    row.flash:SetColorTexture(0, 1, 0, alpha)
                    if age >= 1.5 then
                        row.flash:SetColorTexture(0, 1, 0, 0)
                        self:SetScript("OnUpdate", nil)
                    end
                end)
                break
            end
        end
        Panel.Refresh()
    end
end)

-- ── Visibility helpers ────────────────────────────────────────────────────────

function Panel.Show()
    Panel.AnchorToEJ()
    frame:Show()
    Panel.Refresh()
end

function Panel.Hide()
    frame:Hide()
end

function Panel.IsShown()
    return frame:IsShown()
end

function Panel.IsMinimized()
    local db = _G[VCA.CHAR_DB_NAME]
    return db and db.minimized or false
end

function Panel.SetMinimized(val)
    local db = _G[VCA.CHAR_DB_NAME]
    if db then
        db.minimized = val and true or false
    end
end

-- ── Live spec-change / loot-data update ───────────────────────────────────────
-- When the player changes their loot spec setting, or when the EJ finishes
-- loading loot data for a newly selected instance, refresh both columns.

local specChangeFrame = CreateFrame("Frame")
specChangeFrame:RegisterEvent("PLAYER_LOOT_SPEC_UPDATED")
specChangeFrame:RegisterEvent("EJ_LOOT_DATA_RECIEVED")
specChangeFrame:RegisterEvent("CHALLENGE_MODE_START")
specChangeFrame:RegisterEvent("CHALLENGE_MODE_COMPLETED")
specChangeFrame:RegisterEvent("CHALLENGE_MODE_RESET")
specChangeFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
specChangeFrame:SetScript("OnEvent", function(self, event, ...)
    if event == "PLAYER_LOOT_SPEC_UPDATED" then
        if _currentVoidcacheID and frame:IsShown() then
            -- Bust the tooltip cache using a different voidcache ID so the next
            -- SetItemByID call fetches fresh spec data (same pattern as BonusRollConfirm).
            if C_TooltipInfo and C_TooltipInfo.GetItemByID then
                local bustID = nil
                for _, id in pairs(VCA.DungeonVoidcacheIDs or {}) do
                    if id ~= _currentVoidcacheID then
                        bustID = id;
                        break
                    end
                end
                if not bustID then
                    for _, id in pairs(VCA.RaidEncounterCacheIDs or {}) do
                        if id ~= _currentVoidcacheID then
                            bustID = id;
                            break
                        end
                    end
                end
                if bustID then
                    C_TooltipInfo.GetItemByID(bustID)
                end
            end
            -- Re-show tooltip immediately if it is already open over the icon.
            if GameTooltip:IsShown() and GameTooltip:GetOwner() == voidcacheIconBtn then
                ShowVoidcacheTooltip(voidcacheIconBtn)
            end
        end
        Panel.Refresh()
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        -- Retry showing the icon if item data arrived after the initial Refresh.
        local itemID,success = ...
        if frame:IsShown() and success~=false and _s.pendingItems[itemID] and not _s.redrawQueued then
            _s.redrawQueued=true
            C_Timer.After(.15,function()
                _s.redrawQueued=false
                if frame:IsShown() and Panel.sourceID then Panel.RefreshItemColumn() end
            end)
        end
        if itemID == _currentVoidcacheID and frame:IsShown() and not voidcacheIconBtn:IsShown() then
            local texture = select(10, C_Item.GetItemInfo(itemID))
            if texture then
                voidcacheIconTex:SetTexture(texture)
                voidcacheIconBtn:Show()
            end
        end
    else
        Panel.Refresh()
    end
end)

local zoneResetFrame = CreateFrame("Frame")
zoneResetFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
zoneResetFrame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
zoneResetFrame:SetScript("OnEvent", function()
    Panel.ClearContext()
    Panel.Hide()
end)
