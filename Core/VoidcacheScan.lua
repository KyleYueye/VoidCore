-- A single scan owns the loot spec. Stage each verified pool before committing.
local _, VCA = ...
local Scan = {}
VCA.VoidcacheScan = Scan
local mp, raid = VCA.ContentType.MYTHIC_PLUS, VCA.ContentType.RAID
local raidContext = {[14]=3,[15]=5,[16]=6}
local callbacks, active = {},nil
local frame = CreateFrame("Frame")
local function message(s) DEFAULT_CHAT_FRAME:AddMessage("|cffbd94ff虚空核心|r "..s) end
function Scan.SetProgressCallback(fn) callbacks[mp]=fn end
function Scan.SetRaidProgressCallback(fn) callbacks[raid]=fn end
function Scan.IsRunning() return active ~= nil and active.kind==mp end
function Scan.IsRaidRunning() return active ~= nil and active.kind==raid end

function Scan.CanScan()
    if InCombatLockdown() then return false,"COMBAT" end
    if IsInInstance() then return false,"INSTANCE" end
    return true
end

local function finish(s,status,manual)
    if active ~= s then return end
    active=nil
    frame:UnregisterAllEvents()
    if not manual and GetLootSpecialization() ~= s.original then
        if InCombatLockdown() then
            frame.pending = s.original
            frame.expected = s.expected
            frame:RegisterEvent("PLAYER_REGEN_ENABLED")
        else
            SetLootSpecialization(s.original)
        end
    end
    local cb = callbacks[s.kind]
    if cb then cb(nil,nil,nil,nil,status) end
end
frame:SetScript("OnEvent",function(self,event)
    if event=="PLAYER_REGEN_ENABLED" then
        self:UnregisterEvent(event)
        if self.pending and self.expected==GetLootSpecialization() then SetLootSpecialization(self.pending) end
        self.pending=nil
    elseif active then
        if event=="PLAYER_REGEN_DISABLED" then finish(active,"COMBAT")
        elseif event=="PLAYER_ENTERING_WORLD" then finish(active,"ABORTED")
        elseif active.expected and GetLootSpecialization()~=active.expected then
            finish(active,"ABORTED",true)
        end
    end
end)

local function same(a,b)
    if not a or not b then return false end
    for k in pairs(a) do if not b[k] then return false end end
    for k in pairs(b) do if not a[k] then return false end end
    return true
end

local function parse(s,job)
    local names = {}
    for _,item in ipairs(job.pool) do
        local name = C_Item.GetItemInfo(item)
        if not name or name=="" or names[name] then return end
        names[name]=item
    end
    local tip
    if s.kind==mp then tip=C_TooltipInfo.GetItemByID(job.cache,nil,16,10)
    else tip=C_TooltipInfo.GetItemByID(job.cache,nil,raidContext[s.diff]) end
    if not tip or not tip.lines or #tip.lines<7 then return end
    local available={}
    for _,line in ipairs(tip.lines) do
        local text=line.leftText
        if issecretvalue and issecretvalue(text) then return end
        if type(text)=="string" then
            local clean=text:gsub("|c%x%x%x%x%x%x%x%x",""):gsub("|cn[%w_]+:",""):gsub("|r","")
            local name=clean:match("^%s*%-%s*(.-)%s*$") or clean:match("^%s*•%s*(.-)%s*$")
            if name then
                local item=names[name]
                if not item or available[item] then return end
                available[item]=true
            end
        end
    end
    if next(available) then return available end
end

local function commit(s)
    local db=_G[VCA.CHAR_DB_NAME]
    if not db or s.ok==0 then
        message("未读到可核对的掉落列表，已保留原标记和备份。")
        return finish(s,"ABORTED")
    end
    local slot=s.kind==mp and "mythicPlus" or "raid"
    local backup=db.obtainedBackup or {}
    local before,after={},{}
    local tier
    if s.kind==mp then tier=true end
    for _,j in ipairs(s.jobs) do
        if j.available then
            for _,item in ipairs(j.pool) do
                local key=VCA.Data.BuildKey(s.kind,j.id,s.diff,j.spec,item)
                local function stage(k,v)
                    before[k]=db.obtained[k] or false
                    after[k]=v or false
                end
                if tier then
                    -- Legacy bare entries represented both tiers. Preserve the low half.
                    if db.obtained[key] then stage(key,false) stage(key..":L",true) end
                    stage(key..":H",not j.available[item])
                else
                    stage(key,not j.available[item])
                end
            end
        end
    end
    backup[slot], backup[slot.."Time"], backup[slot.."Scoped"] = before,time(),true
    if slot=="raid" then backup.raidDiffID=s.diff end
    db.obtainedBackup=backup
    for k,v in pairs(after) do db.obtained[k]=v or nil end
    message(("已更新 %d 组掉落池，跳过 %d 组。跳过的标记保持不变。"):format(s.ok,#s.jobs-s.ok))
    finish(s,"COMPLETE")
    for _,panel in ipairs({VCA.Panel,VCA.DungeonOverview,VCA.RaidOverview}) do
        if panel.frame and panel.frame:IsShown() then panel.Refresh() end
    end
end

local step
local function later(s,delay)
    C_Timer.After(delay,function() if active==s then step(s) end end)
end
step=function(s)
    local allowed,reason=Scan.CanScan()
    if not allowed then return finish(s,reason=="COMBAT" and "COMBAT" or "ABORTED") end
    local j=s.jobs[s.index]
    if not j then return commit(s) end
    if s.expected~=j.spec then
        s.expected=j.spec
        if GetLootSpecialization()~=j.spec then
            SetLootSpecialization(j.spec)
            return later(s,1.2)
        end
    end
    if GetLootSpecialization()~=j.spec then return finish(s,"ABORTED",true) end
    local cb=callbacks[s.kind]
    if cb then cb(j.specIndex,s.numSpecs,j.pos,s.numSources,nil) end
    local ok,items=pcall(parse,s,j)
    if not ok then items=nil end
    j.tries=j.tries+1
    if same(j.last,items) then
        j.available=items
        s.ok=s.ok+1
    elseif j.tries<6 then
        j.last=items
        return later(s,0.35)
    end
    s.index=s.index+1
    later(s,0.12)
end

local function start(kind,diff)
    local can,reason=Scan.CanScan()
    if not can then return false,reason end
    if active then message("已有扫描正在运行。") return false,"RUNNING" end
    if not VCA.SeasonData then return false,"NO_SEASON_DATA" end
    if kind==raid and not raidContext[diff] then message("当前团队难度不支持扫描。") return false,"DIFFICULTY" end
    local ids={}
    local mapping=kind==mp and VCA.DungeonVoidcacheIDs or VCA.RaidEncounterCacheIDs
    for id in pairs(mapping or {}) do ids[#ids+1]=id end
    table.sort(ids)
    local s={kind=kind,diff=diff,jobs={},index=1,ok=0,original=GetLootSpecialization(),
        numSpecs=GetNumSpecializations(),numSources=#ids}
    for i=1,s.numSpecs do
        local spec=GetSpecializationInfo(i)
        if spec and spec>0 then
            for pos,id in ipairs(ids) do
                local pool=VCA.LootPool.GetItemsForSpec(kind,id,diff,VCA.SpecInfo.GetPlayerClassID(),spec)
                if pool and #pool>0 then
                    s.jobs[#s.jobs+1]={spec=spec,specIndex=i,pos=pos,id=id,pool=pool,cache=mapping[id],tries=0}
                end
            end
        end
    end
    if #s.jobs==0 then
        message("还没有可核对的本赛季宝箱。实际掷骰后可学习宝箱编号，冒险指南的装备列表可独立使用。")
        return false,"NO_ITEMS"
    end
    active=s
    frame:RegisterEvent("PLAYER_REGEN_DISABLED")
    frame:RegisterEvent("PLAYER_LOOT_SPEC_UPDATED")
    frame:RegisterEvent("PLAYER_ENTERING_WORLD")
    if callbacks[kind] then callbacks[kind](1,s.numSpecs,1,#ids,nil) end
    later(s,0)
    return true
end
function Scan.Start() return start(mp,VCA.MythicPlusEJDifficulty) end
function Scan.StartRaid(diff) return start(raid,diff or 16) end

function Scan.RestoreBackup(kind)
    local db=_G[VCA.CHAR_DB_NAME]
    local b=db and db.obtainedBackup
    if not b or active then return false,"NO_BACKUP" end
    local n,used=0,false
    for _,slot in ipairs({"mythicPlus","raid"}) do
        local saved=b[slot]
        if saved and (not kind or kind==slot:lower()) and (b[slot.."Scoped"] or next(saved)) then
            -- Old versions sometimes produced empty raid backups due to a parsing bug.
            -- Merge legacy backups without deleting new loot or unrelated keys.
            for key,v in pairs(saved) do
                db.obtained[key]=v or nil
                n=n+1
                used=true
            end
        end
    end
    return used,n
end
function Scan.GetBackupInfo()
    local db=_G[VCA.CHAR_DB_NAME]
    local b=db and db.obtainedBackup
    if b then return b.mythicPlusTime,b.raidTime end
end

