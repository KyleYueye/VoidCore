-- The history browser reads event snapshots, never replays them into the pool.
local _, VCA = ...
local H = {}
VCA.History = H
local win, refresh, search, allChars, recent, group
local offset=0
local entries, shown = {}, {}
local COUNT = 10
local modes = {"全部","大秘境","团本","手动","收藏命中"}
local diffNames = {[14]="普通",[15]="英雄",[16]="史诗",[17]="随机"}
local function identity()
    local name = UnitName("player") or "当前角色"
    local realm = GetRealmName() or ""
    return UnitGUID("player") or name.."-"..realm, name, realm
end

local function describe(e,owner)
    local sd=VCA.SeasonData or {}
    local kind,id=VCA.Detection.Resolve(e)
    if e.savedKind then kind,id=e.savedKind,e.savedID end
    local missing={}
    if not kind or not id then missing[#missing+1]="掉落来源" end
    if not e.manual and (not e.specID or e.specID==0) then missing[#missing+1]="拾取专精" end
    kind,id=kind or e.sourceType,id or e.sourceID
    local location,level,instance
    if kind=="MYTHIC_PLUS" then
        location=(sd.dungeonVoidcacheNames or {})[id] or ("地下城 "..tostring(id or "?"))
        level=e.keyLevel and ("+"..e.keyLevel) or (e.isHighTier==true and "≥10" or e.isHighTier==false and "<10" or "未知")
        if e.manual and e.guidePreview then level="史诗" end
        if not e.keyLevel and e.isHighTier==nil and not e.manual then missing[#missing+1]="钥石层数" end
    elseif kind=="RAID" or e.raidInstanceID then
        kind="RAID"
        local raidID=e.raidInstanceID or (id and sd.raids and sd.raids[id] and sd.raids[id].instanceID)
        instance=raidID and EJ_GetInstanceInfo and EJ_GetInstanceInfo(raidID)
        location=(sd.raidEncounterCacheNames or {})[id] or instance or ("团本 "..tostring(raidID or id or "?"))
        level=diffNames[e.difficultyID] or "未知"
    else
        location,level="来源未知","—"
    end
    location=e.savedSource or location
    local spec
    if e.specID and e.specID>0 then spec=select(2,GetSpecializationInfoByID(e.specID)) end
    spec=spec or "—"
    local ts=e.timestamp or 0
    local dateText=ts>0 and date("%Y-%m-%d %H:%M",ts) or "时间未知"
    local item=(e.itemLink and e.itemLink:match("%[(.-)%]")) or
        (e.itemID and C_Item.GetItemNameByID(e.itemID)) or ("物品 "..tostring(e.itemID or "?"))
    if e.unverified and #missing==0 then missing[1]="掉落池匹配" end
    local status=e.manual and "手动" or e.wanted and "收藏" or "自动"
    local text=table.concat({item,tostring(e.itemID or ""),location,instance or "",level,spec,
        dateText,owner.name,owner.realm or "",status,kind=="RAID" and "团本" or kind=="MYTHIC_PLUS" and "大秘境" or ""}," ")
    return {e=e,ts=ts,kind=kind,item=item,location=location,instance=instance,level=level,spec=spec,
        date=dateText,owner=owner,status=status,text=text:lower(),missing=table.concat(missing,"、")}
end

local duplicateCount=0
local function collect()
    wipe(entries)
    duplicateCount=0
    local guid,name,realm=identity()
    local seen={}
    local function add(key,owner)
        for _,e in ipairs(owner.log or {}) do
            local fingerprint
            if allChars and not e.manual and e.timestamp and e.itemLink and e.itemLink~="" then
                fingerprint=e.timestamp.."|"..e.itemLink.."|"..tostring(e.specID)
            end
            if fingerprint and seen[fingerprint] and seen[fingerprint]~=key then
                duplicateCount=duplicateCount+1
            else
                if fingerprint then seen[fingerprint]=key end
                local record=describe(e,owner)
                record.guid=key
                entries[#entries+1]=record
            end
        end
    end
    add(guid,{name=name,realm=realm,log=VCA.Data.GetBonusRollLog()})
    if allChars then
        for key,owner in pairs(_G[VCA.GLOBAL_DB_NAME].historyByCharacter or {}) do
            if key~=guid then add(key,owner) end
        end
    end
    table.sort(entries,function(a,b)
        if a.ts~=b.ts then return a.ts>b.ts end
        return a.text<b.text
    end)
end

-- Only the active character's saved variables are writable. For other
-- characters, remove the cached row and consume the same deletion once on
-- their next login. Counts preserve separate occurrences of identical rolls.
local function recordKey(e)
    return table.concat({tostring(e.timestamp),tostring(e.itemID),e.itemLink or "",
        tostring(e.sourceType),tostring(e.sourceID),tostring(e.raidInstanceID),
        tostring(e.difficultyID),tostring(e.keyLevel),tostring(e.isHighTier),
        tostring(e.specID),tostring(e.manual),tostring(e.itemLevel)},"\031")
end
local function syncDeletions(db,guid,log)
    local pending=db.historyRemovals and db.historyRemovals[guid]
    if not pending then return end
    for i=#log,1,-1 do
        local key=recordKey(log[i])
        if (pending[key] or 0)>0 then
            table.remove(log,i)
            pending[key]=pending[key]-1
        end
    end
    db.historyRemovals[guid]=nil
end
function H.Changed()
    local db=_G[VCA.GLOBAL_DB_NAME]
    if not db then return end
    local guid,name,realm=identity()
    db.historyByCharacter=db.historyByCharacter or {}
    syncDeletions(db,guid,VCA.Data.GetBonusRollLog())
    -- Each character owns its own log. The global SavedVariables file serializes
    -- its own snapshot on logout, and we replace that snapshot on next login.
    db.historyByCharacter[guid]={name=name,realm=realm,log=VCA.Data.GetBonusRollLog()}
    if win and win:IsShown() then
        local top=offset>0 and shown[offset+1]
        collect()
        refresh(top and top.e)
    end
end

local DELETE_DIALOG="VOIDCORE_REMOVE_HISTORY_ROW"
local function removeRecord(r)
    if not r then return end
    local db=_G[VCA.GLOBAL_DB_NAME]
    local guid=identity()
    local owner=db.historyByCharacter and db.historyByCharacter[r.guid]
    local log=r.guid==guid and VCA.Data.GetBonusRollLog() or (owner and owner.log)
    -- Rows are recycled by scrolling, search and live updates. Only the
    -- original table shown in the confirmation dialog may be removed.
    for i,e in ipairs(log or {}) do
        if e==r.e then
            if r.guid~=guid then
                db.historyRemovals=db.historyRemovals or {}
                local pending=db.historyRemovals[r.guid] or {}
                local key=recordKey(e)
                pending[key]=(pending[key] or 0)+1
                db.historyRemovals[r.guid]=pending
            end
            table.remove(log,i)
            H.Changed()
            return
        end
    end
end
StaticPopupDialogs[DELETE_DIALOG]={
    text="删除这条拾取记录？\n\n%s\n\n|cffc2bfd6保留收藏和已获取状态。删除后无法恢复。|r",
    button1="删除",button2="取消",timeout=0,whileDead=true,hideOnEscape=true,
    OnAccept=function(_,record) removeRecord(record) end
}
local function confirmDelete(row)
    local r=row.data
    if not r then return end
    GameTooltip:Hide()
    local realm=r.owner.realm
    local owner=r.owner.name..(realm and realm~="" and ("-"..realm) or "")
    local details=owner.."   "..r.date.."\n|cffffdc82"..r.item.."|r\n"..r.location.."   "..r.level.."   "..r.status
    if StaticPopup_Hide then StaticPopup_Hide(DELETE_DIALOG) end
    StaticPopup_Show(DELETE_DIALOG,details,nil,r)
end
local function label(parent,x,y,w,font)
    local fs=parent:CreateFontString(nil,"OVERLAY",font or "GameFontHighlightSmall")
    fs:SetPoint("TOPLEFT",parent,"TOPLEFT",x,-y)
    fs:SetSize(w,20)
    fs:SetWordWrap(false)
    fs:SetJustifyH("LEFT")
    return fs
end
-- Shared palette and hierarchy for the journal, overviews and history.
local Style={}
VCA.Style=Style
local white="Interface\\Buttons\\WHITE8X8"
function Style.Stripe(parent,y,h,r,g,b,a)
    local t=parent:CreateTexture(nil,"BACKGROUND",nil,1)
    t:SetPoint("TOPLEFT",parent,"TOPLEFT",1,-y)
    t:SetPoint("TOPRIGHT",parent,"TOPRIGHT",-1,-y)
    t:SetHeight(h)
    t:SetColorTexture(r,g,b,a)
    return t
end
function Style.Surface(f,header)
    f:SetBackdrop({bgFile=white,edgeFile=white,edgeSize=1})
    f:SetBackdropColor(.038,.045,.087,.986)
    f:SetBackdropBorderColor(.37,.32,.56,.95)
    if header then
        Style.Stripe(f,1,header-1,.135,.108,.235,.96)
        Style.Stripe(f,header,1,.49,.39,.79,.56)
        Style.Stripe(f,header+1,26,.10,.105,.182,1)
    end
    Style.Stripe(f,1,2,.64,.48,.98,1)
end
function Style.Button(parent)
    local b=CreateFrame("Button",nil,parent,"BackdropTemplate")
    b:SetBackdrop({bgFile=white,edgeFile=white,edgeSize=1})
    b:SetBackdropColor(.20,.17,.34,1)
    b:SetBackdropBorderColor(.44,.36,.68,.92)
    b:SetNormalFontObject("GameFontHighlightSmall")
    b:SetDisabledFontObject("GameFontDisableSmall")
    b:SetHighlightFontObject("GameFontNormalSmall")
    local hl=b:CreateTexture(nil,"HIGHLIGHT")
    hl:SetAllPoints(b)
    hl:SetColorTexture(.66,.5,1,.22)
    return b
end
function Style.Row(f,i)
    local t=f:CreateTexture(nil,"BACKGROUND",nil,-6)
    t:SetAllPoints(f)
    t:SetColorTexture(.33,.35,.58,i%2==0 and .125 or .065)
    local hl=f:CreateTexture(nil,"HIGHLIGHT")
    hl:SetAllPoints(f)
    hl:SetColorTexture(.55,.50,1,.16)
end
function Style.Star(parent,size)
    local star=parent:CreateTexture(nil,"ARTWORK")
    star:SetSize(size,size)
    -- A new asset path avoids reusing the previous star from the texture cache.
    -- Clients may bind the texture without returning a boolean.
    local loaded=star:SetTexture("Interface\\AddOns\\VoidCore\\FavoriteSoftGold_v2.tga")
    if loaded~=false and (loaded or star:GetTexture()) then return star end
    -- A newly installed texture can be unavailable until the client restarts.
    star:Hide()
    local glyph=parent:CreateFontString(nil,"OVERLAY","GameFontNormal")
    glyph:SetFont(STANDARD_TEXT_FONT,size,"OUTLINE")
    glyph:SetText("★")
    glyph:SetTextColor(1,.87,.18)
    glyph:SetShadowColor(.52,.29,.04,.8)
    glyph:SetShadowOffset(0,-1)
    return glyph
end
function Style.SetStar(star,active)
    if star.SetDesaturated then
        star:SetDesaturated(not active)
    else
        if active then star:SetTextColor(1,.87,.18) else star:SetTextColor(.7,.73,.85) end
    end
    star:SetAlpha(active and 1 or .53)
end
local function button(parent,x,y,w,title,fn)
    local b=Style.Button(parent)
    b:SetPoint("TOPLEFT",parent,"TOPLEFT",x,-y)
    b:SetSize(w,24)
    b:SetText(title)
    b:SetScript("OnClick",fn)
    return b
end
local function band(parent,x,y,w,h,r,g,b,a)
    local t=parent:CreateTexture(nil,"BACKGROUND")
    t:SetPoint("TOPLEFT",parent,"TOPLEFT",x,-y)
    t:SetSize(w,h)
    t:SetColorTexture(r,g,b,a)
    return t
end

function H.Attach(parent)
    local b=button(parent,0,0,88,"拾取记录",function() H.Open() end)
    b:ClearAllPoints()
    b:SetPoint("TOPRIGHT",parent,"TOPRIGHT",-42,-10)
    local refreshButton=Style.Button(parent)
    refreshButton:SetSize(100,24)
    refreshButton:SetPoint("RIGHT",b,"LEFT",-7,0)
    refreshButton:SetText("更新赛季副本")
    refreshButton:SetScript("OnEnter",function(self)
        local sd=VCA.SeasonData
        GameTooltip:SetOwner(self,"ANCHOR_BOTTOM")
        GameTooltip:SetText("更新赛季副本和掉落表")
        if sd.live and sd.ts then
            GameTooltip:AddLine("上次更新  "..date("%Y-%m-%d %H:%M",sd.ts),.6,.87,.83)
        end
        GameTooltip:AddLine(VCA.LiveSeason.status,.81,.78,.94,true)
        GameTooltip:AddLine("关闭指南后在副本外、脱战时执行。",.7,.73,.83)
        GameTooltip:Show()
    end)
    refreshButton:SetScript("OnLeave",function() GameTooltip:Hide() end)
    refreshButton:SetScript("OnClick",function()
        GameTooltip:Hide()
        VCA.LiveSeason.Refresh()
    end)
end

-- The manual level is a snapshot. A guide link may describe a different
-- difficulty, or scale differently after a patch. Never substitute that level.
local function matchesSnapshot(e)
    if not e.itemLevel or not e.itemLink or not C_Item.GetDetailedItemLevelInfo then return false end
    local ok,level=pcall(C_Item.GetDetailedItemLevelInfo,e.itemLink)
    return ok and level==e.itemLevel
end
local function tooltip(row)
    local r=row.data
    if not r then return end
    local e=r.e
    GameTooltip:SetOwner(row,"ANCHOR_RIGHT")
    if e.manual and not matchesSnapshot(e) then
        GameTooltip:SetText(r.item,1,1,1)
        if e.itemLevel then
            GameTooltip:AddLine("物品等级 "..e.itemLevel,1,.83,.33)
        else
            GameTooltip:AddLine("标记时未记录装等",.72,.76,.83)
        end
    elseif e.itemLink and (e.itemLink:find("|Hitem:",1,true) or e.itemLink:match("^item:")) then
        GameTooltip:SetHyperlink(e.itemLink)
    elseif e.itemID then GameTooltip:SetItemByID(e.itemID)
    else GameTooltip:SetText(r.item) end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(r.owner.name.." - "..(r.owner.realm or "").."    "..r.date,.82,.76,1)
    GameTooltip:AddLine((r.instance and r.instance~=r.location and (r.instance.." · ") or "")..r.location.."  "..r.level.."  "..r.spec,1,1,1)
    GameTooltip:AddLine("物品 ID  "..tostring(e.itemID or "?").."    "..r.status,.7,.8,.9)
    if e.archived then GameTooltip:AddLine("往季记录",.8,.8,.8) end
    if e.poolReset then GameTooltip:AddLine("本次拾取后掉落池已重置",1,.76,.28) end
    if r.missing~="" then GameTooltip:AddLine("未能核实 "..r.missing,1,.76,.28) end
    GameTooltip:Show()
end

local function create()
    win=CreateFrame("Frame","VCAHistoryWindow",UIParent,"BackdropTemplate")
    win:Hide()
    win:SetSize(850,500)
    win:SetScale(math.min(1,(UIParent:GetWidth()-24)/850,(UIParent:GetHeight()-24)/500))
    win:SetPoint("CENTER")
    win:SetClampedToScreen(true)
    win:SetFrameStrata("HIGH")
    win:SetFrameLevel(100) -- Above journal panels, below confirmation dialogs.
    win:SetMovable(true)
    win:EnableMouse(true)
    win:RegisterForDrag("LeftButton")
    win:SetScript("OnDragStart",function(self) self:StartMoving() end)
    win:SetScript("OnDragStop",function(self) self:StopMovingOrSizing() end)
    win:SetScript("OnHide",function()
        if StaticPopup_Hide then StaticPopup_Hide(DELETE_DIALOG) end
        search:ClearFocus()
        wipe(entries)
        wipe(shown)
    end)
    Style.Surface(win)
    tinsert(UISpecialFrames,"VCAHistoryWindow")
    local x=CreateFrame("Button",nil,win,"UIPanelCloseButton")
    x:SetPoint("TOPRIGHT",-4,-4)
    x:SetScript("OnClick",function() win:Hide() end)
    Style.Stripe(win,3,39,.135,.108,.235,.96)
    label(win,20,15,265,"GameFontNormalLarge"):SetText("|cffc49aff虚空核心|r   |cfff1ecff拾取记录|r")
    local stats=label(win,266,15,538,"GameFontHighlight")
    stats:SetJustifyH("RIGHT")
    local scope=button(win,17,48,99,"当前角色",function()
        allChars=not allChars
        offset=0
        collect()
        refresh()
    end)
    local period=button(win,120,48,86,"全部时间",function() recent=not recent offset=0 refresh() end)
    local tabs={}
    for i,title in ipairs(modes) do
        local idx=i
        local tab=button(win,211+(i-1)*77,48,75,title,function() group=idx offset=0 refresh() end)
        tab.underline=band(tab,1,21,73,2,1,.82,.38,1)
        tabs[i]=tab
    end
    search=CreateFrame("EditBox",nil,win,"InputBoxTemplate")
    search:SetPoint("TOPLEFT",win,"TOPLEFT",612,-48)
    search:SetSize(185,24)
    search:SetAutoFocus(false)
    search:SetMaxLetters(80)
    search:SetScript("OnEscapePressed",function(self) self:ClearFocus() end)
    search:SetScript("OnEnterPressed",function(self) self:ClearFocus() end)
    local hint=label(win,614,50,178)
    hint:SetText("|cffaaa5be搜索装备、角色、首领或 ID|r")
    search:SetScript("OnTextChanged",function(self)
        hint:SetShown(self:GetText()=="")
        if win:IsShown() then offset=0 refresh() end
    end)
    button(win,803,48,30,"×",function() search:SetText("") search:ClearFocus() end)
    local col={8,118,208,424,568,633,718}
    local widths={108,84,212,138,60,80,58}
    local headers={"拾取时间","角色","装备","副本 / 首领","难度","拾取专精","记录"}
    band(win,17,86,816,26,.35,.26,.52,.46)
    for j,v in ipairs(headers) do label(win,17+col[j],89,widths[j]):SetText("|cffddcaff"..v.."|r") end
    local rows={}
    for i=1,COUNT do
        local r=CreateFrame("Button",nil,win)
        rows[i]=r
        r:SetSize(816,32)
        r:SetPoint("TOPLEFT",win,"TOPLEFT",17,-112-(i-1)*32)
        if i%2==1 then band(r,0,0,816,32,.39,.33,.56,.14) end
        local hl=r:CreateTexture(nil,"HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(.47,.38,.8,.24)
        r.icon=r:CreateTexture(nil,"ARTWORK")
        r.icon:SetSize(23,23)
        r.icon:SetTexCoord(0.06, 0.94, 0.06, 0.94)
        r.icon:SetPoint("LEFT",col[3],0)
        r.fields={}
        for j=1,#headers do
            local pad=j==3 and 29 or 0
            r.fields[j]=label(r,col[j]+pad,6,widths[j]-pad)
        end
        local del=CreateFrame("Button",nil,r)
        r.delete=del
        del:SetSize(26,26)
        del:SetPoint("RIGHT",r,"RIGHT",-4,0)
        del:SetNormalFontObject("GameFontNormalLarge")
        del:SetText("|cffff9b9b×|r")
        local glow=del:CreateTexture(nil,"HIGHLIGHT")
        glow:SetAllPoints(del)
        glow:SetColorTexture(.96,.22,.29,.23)
        del:SetScript("OnEnter",function(self)
            GameTooltip:SetOwner(self,"ANCHOR_RIGHT")
            GameTooltip:SetText("删除这条记录")
            GameTooltip:Show()
        end)
        del:SetScript("OnLeave",function() GameTooltip:Hide() end)
        del:SetScript("OnClick",function() confirmDelete(r) end)
        r:SetScript("OnEnter",tooltip)
        r:SetScript("OnLeave",function() GameTooltip:Hide() end)
        r:SetScript("OnClick",function(self)
            local e=self.data.e
            if e.manual and not matchesSnapshot(e) then
                if IsModifiedClick and IsModifiedClick("CHATLINK") and ChatEdit_InsertLink then
                    local suffix=e.itemLevel and (" (装等 "..e.itemLevel..")") or ""
                    ChatEdit_InsertLink("["..self.data.item.."]"..suffix)
                end
                return
            end
            local link=e.itemLink
            if not link or link=="" then link=select(2,C_Item.GetItemInfo(e.itemID)) end
            if link then HandleModifiedItemClick(link) end
        end)
    end
    local empty=label(win,30,246,790,"GameFontHighlight")
    empty:SetJustifyH("CENTER")
    local foot=label(win,21,448,565)
    local counter=label(win,620,448,209)
    counter:SetJustifyH("RIGHT")
    -- Reuse just the visible rows. Wheel movement never scans or refilters the log.
    local bar=CreateFrame("Slider",nil,win)
    bar:SetOrientation("VERTICAL")
    bar:SetPoint("TOPRIGHT",win,"TOPRIGHT",-4,-112)
    bar:SetSize(12,COUNT*32)
    bar:SetValueStep(1)
    if bar.SetObeyStepOnDrag then bar:SetObeyStepOnDrag(true) end
    band(bar,4,0,4,COUNT*32,.20,.18,.31,1)
    local thumb=bar:CreateTexture(nil,"ARTWORK")
    thumb:SetSize(6,32)
    thumb:SetColorTexture(.67,.56,.96,.95)
    bar:SetThumbTexture(thumb)
    local syncing=false
    local function render()
        local limit=math.max(0,#shown-COUNT)
        offset=math.max(0,math.min(limit,offset))
        syncing=true
        if limit>0 then
            thumb:SetHeight(math.max(24,COUNT*32*COUNT/#shown))
            bar:SetMinMaxValues(0,limit)
            bar:SetValue(offset)
            bar:Show()
        else
            bar:Hide()
        end
        syncing=false
        counter:SetText(#shown>0 and ("|cffc9b9f9%d–%d|r  /  %d"):format(offset+1,math.min(offset+COUNT,#shown),#shown) or "")
        for i,row in ipairs(rows) do
            local r=shown[offset+i]
            row.data=r
            row:SetShown(r~=nil)
            if r then
                local e,f=r.e,row.fields
                row.icon:SetTexture(e.itemID and C_Item.GetItemIconByID(e.itemID) or 134400)
                f[1]:SetText("|cffbab6cd"..(r.ts>0 and r.date:sub(3) or r.date).."|r")
                f[2]:SetText(r.owner.name)
                f[3]:SetText("|cffcf9bff"..r.item.."|r")
                f[4]:SetText(r.location)
                f[5]:SetText("|cff94dacf"..r.level.."|r")
                f[6]:SetText(r.spec)
                f[7]:SetText((e.manual and "|cffb9b8d9" or e.wanted and "|cffffd374" or "|cff94dacf")..r.status.."|r")
                if row:IsMouseOver() and not row.delete:IsMouseOver() then tooltip(row) end
            end
        end
    end
    local function move(value)
        local nextOffset=math.max(0,math.min(#shown-COUNT,math.floor(value+.5)))
        if nextOffset==offset then return end
        offset=nextOffset
        GameTooltip:Hide()
        render()
    end
    bar:SetScript("OnValueChanged",function(_,value)
        if not syncing then move(value) end
    end)
    local function wheel(_,delta)
        if delta~=0 then
            move(offset-(delta>0 and 1 or -1)*math.max(1,math.floor(math.abs(delta)+.5)))
        end
    end
    local function enableWheel(f)
        f:EnableMouseWheel(true)
        f:SetScript("OnMouseWheel",wheel)
    end
    enableWheel(win)
    enableWheel(bar)
    for _,row in ipairs(rows) do enableWheel(row) enableWheel(row.delete) end
    refresh=function(anchor)
        wipe(shown)
        local auto,manual,hit=0,0,0
        local query=search:GetText():lower()
        local cutoff=recent and time()-7*86400 or 0
        for _,r in ipairs(entries) do
            local e=r.e
            local ok=group==1 or group==2 and r.kind=="MYTHIC_PLUS" or group==3 and r.kind=="RAID"
                or group==4 and e.manual or group==5 and e.wanted
            if ok and r.ts>=cutoff then
                for word in query:gmatch("%S+") do if not r.text:find(word,1,true) then ok=false break end end
                if ok then
                    shown[#shown+1]=r
                    if e.manual then manual=manual+1 else auto=auto+1 end
                    if e.wanted then hit=hit+1 end
                end
            end
        end
        if anchor then
            for i,r in ipairs(shown) do
                if r.e==anchor then offset=i-1 break end
            end
        end
        scope:SetText(allChars and "|cff8debd2同账号角色|r" or "当前角色")
        period:SetText(recent and "|cff8debd2近 7 天|r" or "全部时间")
        for i,b in ipairs(tabs) do
            local active=i==group
            b.underline:SetShown(active)
            if active then
                b:SetBackdropColor(.39,.26,.63,1)
                b:SetBackdropBorderColor(.79,.66,1,1)
                b:SetText("|cffffe39a"..modes[i].."|r")
            else
                b:SetBackdropColor(.135,.13,.237,1)
                b:SetBackdropBorderColor(.32,.28,.50,1)
                b:SetText(modes[i])
            end
        end
        stats:SetText(("筛选结果  |cfffaf4ff%d|r      自动  |cffbd9cff%d|r      手动  %d      收藏命中  |cffffd374%d|r"):format(#shown,auto,manual,hit))
        foot:SetText(allChars and duplicateCount>0 and ("|cffa9a1c0跨角色重复记录  "..duplicateCount.." 条|r") or "")
        empty:SetShown(#shown==0)
        empty:SetText(#entries==0 and "还没有拾取记录。使用虚空核心获得装备后会自动记录。" or "没有匹配的记录，试试其他关键词或筛选条件。")
        render()
    end
end

function H.Open(query)
    if not win then create() end
    allChars,recent,group,offset=false,false,1,0
    search:SetText(query or "")
    search:ClearFocus()
    collect()
    win:Show()
    refresh()
end

