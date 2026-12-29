local _, VCA = ...
local Style=VCA.Style

-- Shared rows keep favorites, completion and the best spec's odds distinct.
function Style.Overview(overview,raid)
    local kind=raid and VCA.ContentType.RAID or VCA.ContentType.MYTHIC_PLUS
    local f=CreateFrame("Frame",nil,UIParent,"BackdropTemplate")
    f:SetSize(536,444)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:Hide()
    overview.frame=f
    Style.Surface(f,72)
    local function label(parent,x,y,w,font,align)
        local t=parent:CreateFontString(nil,"OVERLAY",font or "GameFontHighlight")
        t:SetPoint("TOPLEFT",parent,"TOPLEFT",x,-y)
        t:SetSize(w,20)
        t:SetWordWrap(false)
        t:SetJustifyH(align or "LEFT")
        return t
    end
    label(f,16,12,240,"GameFontNormalLarge"):SetText("|cffc6acff虚空核心|r   |cfff4f1ff"..(raid and "团本首领" or "赛季地下城").."|r")
    VCA.History.Attach(f)
    local close=CreateFrame("Button",nil,f,"UIPanelCloseButton")
    close:SetPoint("TOPRIGHT",-4,-5)
    close:SetScript("OnClick",function()
        VCA.DungeonOverview.SetMinimized(true)
        overview.Hide()
    end)
    local star=Style.Star(f,17)
    star:SetPoint("TOPLEFT",17,-46)
    local summary=label(f,39,44,480)
    local cols={
        {8,174,raid and "首领" or "地下城","LEFT"},
        {185,54,"收藏","CENTER"},
        {248,110,"推荐专精","LEFT"},
        {360,64,"已获取","CENTER"},
        {430,74,"命中率","RIGHT"}
    }
    for i,col in ipairs(cols) do
        local h=label(f,12+col[1],76,col[2],"GameFontNormal",col[4])
        h:SetText((i==2 and "|cffffd37e" or "|cffc7b9ef")..col[3].."|r")
    end
    local scroll=CreateFrame("ScrollFrame",nil,f)
    scroll:SetPoint("TOPLEFT",12,-103)
    scroll:SetPoint("BOTTOMRIGHT",-12,12)
    local child=CreateFrame("Frame",nil,scroll)
    child:SetWidth(512)
    scroll:SetScrollChild(child)
    scroll:EnableMouseWheel(true)
    local step=41
    local function move(y)
        scroll:SetVerticalScroll(math.max(0,math.min(y,child:GetHeight()-scroll:GetHeight())))
    end
    scroll:SetScript("OnMouseWheel",function(self,d) move(self:GetVerticalScroll()-d*step*2) end)
    local empty=label(child,12,26,488,"GameFontHighlight","CENTER")
    empty:SetText("|cffaeb6d2等待指南掉落数据|r")
    local rows={}
    local function create(i)
        local b=CreateFrame("Button",nil,child)
        b:SetSize(512,step-2)
        b:SetPoint("TOPLEFT",0,-(i-1)*step)
        Style.Row(b,i)
        local row={frame=b}
        row.name=label(b,8,9,174)
        row.count=label(b,185,9,54,"GameFontNormal","CENTER")
        row.icon=b:CreateTexture(nil,"ARTWORK")
        row.icon:SetPoint("LEFT",248,0)
        row.icon:SetSize(21,21)
        row.icon:SetTexCoord(.08,.92,.08,.92)
        row.spec=label(b,275,9,83)
        row.got=label(b,360,9,64,"GameFontHighlightSmall","CENTER")
        row.chance=label(b,430,7,74,"GameFontNormal","RIGHT")
        row.bar=b:CreateTexture(nil,"ARTWORK")
        row.bar:SetPoint("BOTTOMLEFT",430,5)
        row.bar:SetHeight(2)
        row.bar:SetColorTexture(.42,.88,.78,.93)
        local marker=b:CreateTexture(nil,"BORDER")
        marker:SetPoint("TOPLEFT",0,-4)
        marker:SetPoint("BOTTOMLEFT",0,4)
        marker:SetWidth(2)
        marker:SetColorTexture(.99,.74,.34,.95)
        row.marker=marker
        b:SetScript("OnEnter",function(self)
            local entry=row.entry
            GameTooltip:SetOwner(self,"ANCHOR_RIGHT")
            GameTooltip:ClearLines()
            if entry.raidName then GameTooltip:AddLine(entry.raidName,.68,.8,1) end
            GameTooltip:AddDoubleLine(entry.name,("收藏 %d/%d    已获取 %d 件"):format(#entry.items,entry.total,entry.obtained),.84,.78,1,1,.81,.43)
            for _,item in ipairs(entry.items) do
                local info=VCA.Reward.Preview(kind,entry.id,entry.diff,item,entry.key)
                local icon=info.icon and ("|T"..info.icon..":16:16:0:0:100:100:6:94:6:94|t  ") or ""
                local note=entry.unavailable[item] and "  |cffa7abc6其他难度|r" or ""
                GameTooltip:AddLine(icon..VCA.Reward.Label(info,"物品 "..item)..note)
            end
            local best=entry.best
            if best and best.matchRemainingCount then
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine(("推荐专精剩余 %d 件，其中 %d 件已收藏"):format(best.remainingCount,best.matchRemainingCount),.52,.89,.83)
            end
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave",function() GameTooltip:Hide() end)
        b:SetScript("OnClick",function()
            GameTooltip:Hide()
            local id=row.entry.id
            if raid then
                local entry=row.entry
                if not overview.instanceID and EncounterJournal_OpenJournal then
                    EncounterJournal_OpenJournal(entry.journalDiff,entry.instanceID,id)
                elseif EncounterJournal_DisplayEncounter then
                    if not overview.instanceID and EncounterJournal_DisplayInstance then
                        EncounterJournal_DisplayInstance(entry.instanceID)
                    end
                    EncounterJournal_DisplayEncounter(id)
                elseif EncounterJournal_OpenJournal then
                    EncounterJournal_OpenJournal(entry.journalDiff,entry.instanceID,id)
                end
            elseif EncounterJournal_DisplayInstance then
                if NavBar_Reset and EncounterJournal and EncounterJournal.navBar then NavBar_Reset(EncounterJournal.navBar) end
                EncounterJournal_DisplayInstance(id)
            end
        end)
        rows[i]=row
        return row
    end
    function overview.AnchorToEJ()
        if not EncounterJournal then return end
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT",EncounterJournal,"TOPRIGHT",52,0)
        if raid then f:SetPoint("BOTTOMLEFT",EncounterJournal,"BOTTOMRIGHT",52,0) end
    end
    function overview.Refresh()
        if not f:IsShown() then return end
        local journalDiff=raid and (overview.difficultyID or EJ_GetDifficulty() or 14) or VCA.MythicPlusEJDifficulty
        local diff=VCA.RaidLootDifficulty(journalDiff)
        local allRaids=raid and not overview.instanceID
        -- Difficulty can still belong to the previous dungeon on the list.
        if allRaids then
            if not VCA.EligibleRaidDifficulties[diff] then diff=VCA.Difficulty.RAID_NORMAL end
            journalDiff=diff
        end
        local entries,total,eligible,got,withFav={},0,0,0,0
        local function add(id,name,instanceID,raidName)
            local key,tier
            if not raid then key,tier=VCA.Panel.DungeonContext(id) end
            if not id then return end
            local items,count,obtained,current,unavailable=VCA.Data.SourceProgress(kind,id,diff,tier)
            local best
            if #current>0 then
                local scores=VCA.Probability.RankCurrentPlayerSpecsForItems(current,kind,id,diff,tier)
                best=scores and scores[1]
            end
            if #items>0 then total=total+#items withFav=withFav+1 end
            eligible=eligible+count
            got=got+obtained
            local targetDiff=journalDiff
            if allRaids and diff==16 then
                local boss=VCA.SeasonData.raids[id]
                targetDiff=boss and boss.mythicJournalID or diff
            end
            entries[#entries+1]={id=id,name=name or tostring(id),items=items,unavailable=unavailable,
                total=count,obtained=obtained,best=best,diff=diff,journalDiff=targetDiff,key=key,
                instanceID=instanceID,raidName=raidName}
        end
        if allRaids then
            -- The list has no selected instance. Use the season catalog and
            -- never change the journal selection just to render its sidebar.
            local sd=VCA.SeasonData
            local byRaid,ids={},{}
            for id,boss in pairs(sd.raids or {}) do
                local inst=boss.instanceID
                if inst and VCA.LootPool.IsCurrentSeasonRaid(inst) then
                    if not byRaid[inst] then byRaid[inst]={};ids[#ids+1]=inst end
                    byRaid[inst][#byRaid[inst]+1]=id
                end
            end
            table.sort(ids)
            for _,inst in ipairs(ids) do
                local name=(sd.instanceNames or {})[inst] or EJ_GetInstanceInfo(inst)
                local remaining={}
                for _,id in ipairs(byRaid[inst]) do remaining[id]=true end
                for i=1,100 do
                    local title,_,id=EJ_GetEncounterInfoByIndex(i,inst)
                    if not title then break end
                    if remaining[id] then add(id,title,inst,name);remaining[id]=nil end
                end
                table.sort(byRaid[inst])
                for _,id in ipairs(byRaid[inst]) do
                    if remaining[id] then add(id,(sd.raidEncounterCacheNames or {})[id],inst,name) end
                end
            end
        elseif raid then
            for i=1,100 do
                local name,_,id=EJ_GetEncounterInfoByIndex(i,overview.instanceID)
                if not name then break end
                add(id,name,overview.instanceID)
            end
        else
            for _,id in ipairs(VCA.LootPool.GetSeasonDungeonInstanceIDs()) do
                add(id,EJ_GetInstanceInfo(id) or (VCA.SeasonData.instanceNames or {})[id])
            end
            table.sort(entries,function(a,b)
                if (#a.items>0)~=(#b.items>0) then return #a.items>0 end
                local x,y=a.best and a.best.selectedOdds or 0,b.best and b.best.selectedOdds or 0
                if x~=y then return x>y end
                return a.name<b.name
            end)
        end
        local mode=raid and (({[14]="普通",[15]="英雄",[16]="史诗",[17]="随机"})[diff] or "团本") or ""
        summary:SetText(("|cffffd486收藏 %d/%d|r    |cff93e2d0已获取 %d 件|r    |cffddd9f4%d / %d 个%s|r    |cff96ded6%s|r"):format(
            total,eligible,got,withFav,#entries,raid and "首领" or "地下城",mode))
        for i,e in ipairs(entries) do
            local r=rows[i] or create(i)
            r.entry=e
            r.frame:Show()
            r.name:SetText("|cffe7e7fa"..e.name.."|r")
            local n,best=#e.items,e.best
            r.count:SetText((n>0 and "|cffffd37a" or "|cffa3aac3")..n.."/"..e.total.."|r")
            r.marker:SetShown(n>0)
            local ready=best and not best.noItems and best.baseCount>0
            local odds=ready and best.selectedOdds or 0
            local recommend=ready and odds>0
            r.icon:SetShown(not not (recommend and best.specIcon))
            if recommend then r.icon:SetTexture(best.specIcon) end
            r.spec:SetText(recommend and ("|cffc3cae1"..(best.specName or "—").."|r") or "|cff777f9a—|r")
            r.got:SetText((e.obtained>0 and "|cff93e2d0" or "|cffa3aac3")..e.obtained.." 件|r")
            r.chance:SetText(ready and ("|cff88e8d6"..math.floor(100*odds+.5).."%|r") or "|cff777f9a—|r")
            r.bar:SetWidth(math.max(1,74*odds))
            r.bar:SetShown(odds>0)
        end
        for i=#entries+1,#rows do rows[i].frame:Hide() end
        child:SetHeight(math.max(#entries*step,56))
        empty:SetShown(#entries==0)
        move(scroll:GetVerticalScroll())
    end
    function overview.Show(instanceID,difficultyID)
        overview.instanceID,overview.difficultyID=instanceID,difficultyID
        overview.AnchorToEJ()
        if not f:IsShown() then scroll:SetVerticalScroll(0) end
        f:Show()
        overview.Refresh()
    end
    function overview.Hide() f:Hide() end
    function overview.IsShown() return f:IsShown() end
    f:RegisterEvent("PLAYER_LOOT_SPEC_UPDATED")
    if raid then f:RegisterEvent("EJ_LOOT_DATA_RECIEVED") end
    f:SetScript("OnEvent",overview.Refresh)
end

local Overview={}
VCA.DungeonOverview=Overview
Style.Overview(Overview,false)
function Overview.IsMinimized()
    local db = _G[VCA.CHAR_DB_NAME]
    return db and db.overviewMinimized or false
end

function Overview.SetMinimized(val)
    local db = _G[VCA.CHAR_DB_NAME]
    if db then
        db.overviewMinimized = val and true or false
    end
end
