-- Discover the rotation from the client. The original generated dataset
-- stays intact as a fallback. Never issue protected actions or change loot spec.
local _,V = ...
local L, J = V.LootPool, C_EncounterJournal or {}
local A = {status="正在等待赛季数据"}
V.LiveSeason=A
local frame=CreateFrame("Frame")
local state, scheduled, tries, lastList, lastInstance, lastBoss, userClass, userSpec
local extraRaid, entered, force, waiting, hooked, pendingUpdate
local function printV(s) print("|cffbc9aff虚空核心|r "..s) end
local function call(fn,...)
    if type(fn)~="function" then return end
    local ok,a,b,c,d,e,f=pcall(fn,...)
    if ok then return a,b,c,d,e,f end
end
local function positive(x) return type(x)=="number" and x>0 end
local function count(t) local n=0 for _ in pairs(t or {}) do n=n+1 end return n end
local function keys(t)
    local a={} for id in pairs(t) do a[#a+1]=id end table.sort(a) return a
end
local function merge(dst,src) for id in pairs(src) do dst[id]=true end end
local function store()
    local db=_G[V.GLOBAL_DB_NAME]
    db.ptrSeasons=db.ptrSeasons or {}
    return db.ptrSeasons
end
local function safe()
    return not InCombatLockdown() and not IsInInstance() and not (EncounterJournal and EncounterJournal:IsShown())
        and not V.VoidcacheScan.IsRunning() and not V.VoidcacheScan.IsRaidRunning()
end
local function track(name,fn)
    if type(_G[name])=="function" and hooksecurefunc then
        hooksecurefunc(name,function(...) if not L._reentryGuard then fn(...) end end)
    end
end
track("EJ_SelectInstance",function(id) lastInstance,lastBoss=id,nil end)
track("EJ_SelectEncounter",function(id) lastBoss=id end)
track("EJ_SetLootFilter",function(c,s) userClass,userSpec=c,s end)

-- Snapshot and restore the journal within each tick. No guard or filter is
-- left active between frames, including on an error or interruption.
local function journal(fn)
    local tier=call(EJ_GetCurrentTier)
    local inst=call(EJ_GetCurrentInstance) or lastInstance or (EncounterJournal and EncounterJournal.instanceID)
    local encounter=call(EJ_GetCurrentEncounter) or lastBoss or (EncounterJournal and EncounterJournal.encounterID)
    local diff=call(EJ_GetDifficulty)
    local c,s=call(EJ_GetLootFilter)
    local slot=call(J.GetSlotFilter)
    local previous=L._reentryGuard
    L._reentryGuard=true
    local ok,a,b=pcall(fn)
    if positive(tier) and tier~=call(EJ_GetCurrentTier) then call(EJ_SelectTier,tier) end
    if positive(inst) then call(EJ_SelectInstance,inst) end
    if positive(diff) then call(EJ_SetDifficulty,diff) end
    if positive(inst) and positive(encounter) then call(EJ_SelectEncounter,encounter) end
    if slot~=nil then call(J.SetSlotFilter,slot) end
    call(EJ_SetLootFilter,c or userClass or 0,s or userSpec or 0)
    L._reentryGuard=previous
    if not ok then error(a) end
    return a,b
end
local function normalize(s)
    return type(s)=="string" and s:lower():gsub("[%s%p]",""):gsub("·",""):gsub("：","") or ""
end
local function index(nameMap,k,id)
    if k==nil or k=="" or k==0 then return end
    if nameMap[k]==nil then nameMap[k]=id elseif nameMap[k]~=id then nameMap[k]=false end
end
local function weekly()
    local found={}
    local kind=Enum and Enum.WeeklyRewardChestThresholdType and Enum.WeeklyRewardChestThresholdType.Raid
    if not kind or not C_WeeklyRewards then return found end
    for i=1,3 do
        for _,row in ipairs(call(C_WeeklyRewards.GetActivityEncounterInfo,kind,i) or {}) do
            if positive(row.instanceID) then found[row.instanceID]=true end
        end
    end
    return found
end
local function calendar()
    local mythic=C_MythicPlus or {}
    local season=call(mythic.GetCurrentSeason)
    local display=call(mythic.GetCurrentUIDisplaySeason)
    if not positive(display) then display=call(mythic.GetCurrentSeasonValues) end
    if not positive(season) then season=nil end
    if not positive(display) then display=nil end
    return season,display
end

-- Cache format is independent of the add-on version. Interface-only updates
-- must not enumerate the journal. Accept compatible pre-format signatures.
local CACHE_FORMAT=1
local function metadata(sd)
    if sd.cache then return sd.cache end
    local tag,version,build,locale,class,maps=(sd.signature or ""):match(
        "^([^/]+)/([^/]+)/([^/]+)/([^/]+)/(%d+)/%d+/%d+/[^/]*/([^/]*)/")
    local revision=tag and tonumber(tag:match("^2%.4%.0%-xptr%.(%d+)$"))
    if not revision or revision<7 then return end
    sd.cache={format=CACHE_FORMAT,version=version,build=build,locale=locale,class=tonumber(class),maps=maps}
    return sd.cache
end

-- A journal page can lag behind the selection. A complete-looking cache
-- built from one stale page can otherwise hide every raid on the next login.
local function invalidPools(sd)
    if not next(sd.raids or {}) and next(sd.ignored or {}) then
        return "未读到当季团本难度"
    end
    local owners={}
    for id,d in pairs(sd.dungeons or {}) do
        for boss in pairs(d.byEncounter or {}) do
            if positive(boss) then
                if owners[boss] and owners[boss]~=id then return "多个地下城返回了同一首领的掉落" end
                owners[boss]=id
            end
        end
    end
end

local function reusable(sd)
    if not sd or not sd.live or not sd.dungeonInstanceIDs or #sd.dungeonInstanceIDs==0 then return false end
    if invalidPools(sd) then return false end
    local m=metadata(sd)
    if not m or m.format~=CACHE_FORMAT or m.locale~=GetLocale() or m.class~=V.SpecInfo.GetPlayerClassID() then return false end
    -- Earlier scans permanently discarded slotless tokens. Re-read the
    -- journal once for these caches, without touching favorites or history.
    if sd.raids and next(sd.raids) and not m.raidTokens then return false end
    -- flexMythic only meant a scan was scheduled. Retry old gaps once,
    -- even if bind() has already filled them from the bundled table.
    if not m.flexRecovery then
        for _,boss in pairs(sd.raids or {}) do
            if not boss[16] or boss.mythicFallback then return false end
        end
    end
    local version,build=GetBuildInfo()
    if m.version~=version or m.build~=tostring(build) then return false end
    local season,display=calendar()
    if season and season~=sd.season then return false end
    if display and sd.display and display~=sd.display then return false end
    -- A temporary empty/partial map list on login is not a rotation. Compare
    -- only populated ID sets; this does not touch the journal or loot APIs.
    local maps=call(C_ChallengeMode and C_ChallengeMode.GetMapTable)
    if maps and #maps>0 then
        if sd.mode=="指南当前赛季" then return false end
        if #maps>=#sd.dungeonInstanceIDs then
            local ids,seen={},{}
            for _,id in ipairs(maps) do
                if not positive(id) or seen[id] then return true end
                seen[id]=true
                ids[#ids+1]=id
            end
            table.sort(ids)
            if table.concat(ids,",")~=m.maps then return false end
        end
    end
    return true
end

local function scanNote(sd)
    for _,r in pairs(sd.raids or {}) do
        if r.mythicFallback then return "，部分弹性史诗掉落使用内置数据" end
    end
    return sd.incomplete and "，部分团本数据不完整，可手动刷新" or ""
end
local function cacheHit()
    if state or force or not reusable(V.SeasonData) then return false end
    waiting,pendingUpdate,lastList=false,false,nil
    A.status="已使用本地赛季缓存"..scanNote(V.SeasonData)
    return true
end

local function requestMaps()
    call(C_MythicPlus and C_MythicPlus.RequestMapInfo)
    call(C_ChallengeMode and C_ChallengeMode.RequestMapInfo)
end
local function isKeystonePage(name)
    return name=="史诗钥石地下城" or name=="傳奇鑰石地城" or name=="Mythic Keystone Dungeons"
        or (name and _G.MYTHIC_PLUS_DUNGEONS and name==_G.MYTHIC_PLUS_DUNGEONS)
end
-- Midnight's outdoor boss collection is listed beside raids in the EJ.
local function outdoorBossPage(name)
    return name=="至暗之夜" or name=="Midnight"
end
local function discover()
    local cm=C_ChallengeMode or {}
    local maps=call(cm.GetMapTable) or {}
    local n=EJ_GetNumTiers()
    if not n or n<1 then return nil,"冒险指南尚未就绪" end
    local byName,byMap,instances,tiers={},{},{},{}
    for t=n,1,-1 do
        EJ_SelectTier(t)
        local label=call(EJ_GetTierInfo,t) or ""
        local seasonLabel=label:find("当前赛季",1,true) or label:find("本赛季",1,true)
            or label:find("當前賽季",1,true) or label:lower():find("current season",1,true)
        local tier={label=label,season=seasonLabel,party={},raid={}}
        tiers[t]=tier
        for _,raid in ipairs({false,true}) do
            for i=1,128 do
                local id,name,_,_,_,_,_,_,_,displayDiff,map=EJ_GetInstanceByIndex(i,raid)
                if not positive(id) then break end
                if not positive(map) then map=select(10,EJ_GetInstanceInfo(id)) end
                instances[id]={name=name or EJ_GetInstanceInfo(id),mapID=map,raid=raid,tier=t,displayDiff=displayDiff}
                if raid then
                    if outdoorBossPage(instances[id].name) then
                        instances[id]=nil
                    else
                        tier.raid[id]=true
                    end
                elseif not isKeystonePage(instances[id].name) then
                    tier.party[id]=true
                    index(byMap,map,id)
                    index(byName,normalize(name),id)
                end
            end
        end
    end
    local season,display=calendar()
    local selected,raid,where,cmIDs={},{},{},{}
    local mode="钥石地图"
    for _,cmID in ipairs(maps) do
        local name,_,_,_,_,map=call(cm.GetMapUIInfo,cmID)
        local id=positive(map) and (byMap[map] or call(J.GetInstanceForGameMap,map))
        if not positive(id) then id=byName[normalize(name)] end
        if not positive(id) then return nil,"无法匹配钥石地图 "..tostring(name or cmID) end
        if not instances[id] then
            local title,_,_,_,_,_,_,_,_,mapID,_,isRaid=EJ_GetInstanceInfo(id)
            if title and not isRaid then instances[id]={name=title,mapID=mapID or map,raid=false} end
        end
        local info=instances[id]
        if not info or info.raid or (positive(map) and positive(info.mapID) and info.mapID~=map) then
            return nil,"地图与冒险指南不一致 "..tostring(name or cmID)
        end
        if selected[id] then return nil,"多个钥石地图共用同一指南副本，暂不合并 "..info.name end
        selected[id]=true
        cmIDs[#cmIDs+1]=cmID
    end
    local old=V.SeasonData
    local priorKeys=old and old.live and old.mode=="钥石地图" and old.season==season
    if priorKeys and not next(selected) then return nil,"等待钥石地图恢复" end
    local guideOnly={}
    for t=n,1,-1 do
        local tier=tiers[t]
        if tier.season and not next(selected) and next(tier.party) then
            merge(selected,tier.party)
            mode="指南当前赛季"
        end
        -- An explicit seasonal tier can also contain non-keystone instances.
        -- Keep its raid list independent of the challenge rotation.
        if tier.season and mode=="钥石地图" then
            for id in pairs(tier.party) do
                if not selected[id] then guideOnly[#guideOnly+1]=instances[id].name or tostring(id) end
            end
        end
        local matches=next(selected) and count(selected)==count(tier.party)
        for id in pairs(selected) do if not tier.party[id] then matches=false break end end
        -- The regular expansion tab may contain past raids, even when all
        -- dungeons come from that expansion. Require a dedicated seasonal tab.
        if tier.season or (matches and t==n and t>1 and next(tier.raid) and
            count(tier.raid)<count(tiers[t-1].raid) and (function()
                for id in pairs(tier.raid) do if not tiers[t-1].raid[id] then return false end end
                return true
            end)()) then
            for id in pairs(tier.raid) do raid[id]=true where[id]="赛季页" end
        end
    end
    if not next(selected) then return nil,"等待钥石地图或冒险指南当季列表" end
    table.sort(guideOnly)
    if priorKeys and count(selected)<#old.dungeonInstanceIDs then
        local subset=true
        for id in pairs(selected) do if not old.dungeons[id] then subset=false break end end
        if subset then return nil,("钥石地图暂缺（当前 %d，上次 %d）"):format(count(selected),#old.dungeonInstanceIDs) end
    end
    local vault=weekly()
    for id,info in pairs(instances) do
        if info.raid and (vault[id] or vault[info.mapID]) then raid[id]=true where[id]="宝库" end
    end
    if extraRaid and instances[extraRaid] and instances[extraRaid].raid then
        raid[extraRaid]=true where[extraRaid]="手动"
    end
    local class=V.SpecInfo.GetPlayerClassID()
    local specs=V.SpecInfo.GetPlayerSpecs()
    if not class or #specs==0 then return nil,"等待角色专精" end
    local version,build=GetBuildInfo()
    local ids=keys(selected)
    table.sort(cmIDs)
    local rotation=table.concat(ids,",")
    local sig=table.concat({V.VERSION,version,build,GetLocale(),class,season or 0,display or 0,rotation,
        table.concat(cmIDs,","),table.concat(keys(raid),","),mode,table.concat(guideOnly,",")},"/")
    return {ids=ids,rotation=rotation,instances=instances,raids=raid,why=where,mode=mode,guideOnly=guideOnly,
        cache={format=CACHE_FORMAT,raidTokens=true,flexMythic=true,version=version,build=tostring(build),locale=GetLocale(),class=class,maps=table.concat(cmIDs,",")},
        season=season,display=display,class=class,specs=specs,signature=sig,latest=n,
        recent=tiers[n].raid,prior=tiers[n-1] and tiers[n-1].raid or {}}
end

local slots={
    INVTYPE_HEAD="head",INVTYPE_NECK="neck",INVTYPE_SHOULDER="shoulder",INVTYPE_CLOAK="back",
    INVTYPE_BACK="back",INVTYPE_CHEST="chest",INVTYPE_ROBE="chest",INVTYPE_WRIST="wrist",
    INVTYPE_HAND="hands",INVTYPE_HANDS="hands",INVTYPE_WAIST="waist",INVTYPE_LEGS="legs",
    INVTYPE_FEET="feet",INVTYPE_FINGER="finger",INVTYPE_TRINKET="trinket",INVTYPE_WEAPON="1h",
    INVTYPE_WEAPONMAINHAND="1h",INVTYPE_2HWEAPON="2h",INVTYPE_HOLDABLE="offhand",
    INVTYPE_WEAPONOFFHAND="offhand",INVTYPE_SHIELD="offhand",INVTYPE_RANGED="ranged",
    INVTYPE_RANGEDRIGHT="ranged"
}
local armorCosmetic=(Enum and Enum.ItemArmorSubclass and Enum.ItemArmorSubclass.Cosmetic) or 5
-- Raid tokens create class gear but have no equippable inventory slot.
-- The journal still determines which class/spec can receive each token.
local recognizedTokens={}
local function tokenText(text)
    if type(text)~="string" or (issecretvalue and issecretvalue(text)) then return false end
    local s=text:gsub("|c%x%x%x%x%x%x%x%x",""):gsub("|r",""):gsub("%s+",""):lower()
    return s:find("制造一件适合你职业的灵魂绑定套装",1,true)
        or s:find("製造一件適合你職業的靈魂綁定套裝",1,true)
        or (s:find("制造",1,true) and s:find("你的职业",1,true) and s:find("灵魂绑定",1,true) and s:find("套装",1,true))
        or (s:find("create",1,true) and s:find("soulbound",1,true)
            and s:find("set",1,true) and s:find("yourclass",1,true))
end
local function tokenTip(tip)
    if not tip or type(tip.lines)~="table" then return false end
    local lines={}
    for _,line in ipairs(tip.lines) do
        local text=line.leftText
        if type(text)=="string" and not (issecretvalue and issecretvalue(text)) then
            lines[#lines+1]=text
        end
    end
    return tokenText(table.concat(lines))
end
local function describesToken(id,link)
    if recognizedTokens[id] then return true end
    local tips=C_TooltipInfo or {}
    if type(link)=="string" and tokenTip(call(tips.GetHyperlink,link)) then return true end
    if tokenTip(call(tips.GetItemByID,id)) then return true end
    local _,spell=call(C_Item.GetItemSpell,id)
    return positive(spell) and tokenText(call(C_Spell and C_Spell.GetSpellDescription,spell))
end
local function equipment(id,raid,link,attempt)
    if id==6948 or id==258045 then return false end
    -- Five slots, four armor groups per slot. No tooltip needed on cold login.
    if raid and id>=270910 and id<=270929 then return true end
    if not C_Item or not C_Item.GetItemInfoInstant then return nil end
    local _,_,_,loc,_,class,sub=C_Item.GetItemInfoInstant(id)
    if not class then
        call(C_Item.RequestLoadItemDataByID,id)
        return nil
    end
    local gear=(class==2 or class==4) and slots[loc]
    if not gear and not raid then return false end
    if class==4 and sub==armorCosmetic then return false end
    if call(C_Item.IsCosmeticItem,id) or call(C_Item.IsDecorItem,id) or
       call(C_ToyBox and C_ToyBox.GetToyInfo,id) then return false end
    if gear then return true end
    if describesToken(id,link) then
        recognizedTokens[id]=true
        return true
    end
    -- Give uncached tooltips another pass without stalling the whole boss.
    if attempt and attempt<3 and call(C_Item.IsItemDataCachedByID,id)==false then
        call(C_Item.RequestLoadItemDataByID,id)
        return nil
    end
    return false
end

-- The login cache can predate the new filter, including copied raid difficulties.
-- Apply exactly the same decision to display, spec odds and source resolution.
-- Missing metadata is retried by the journal reader, never treated as junk.
function A.FilterEquipment(sd)
    if sd.live and sd.gearFilter==2 then return end
    local allowed,complete,raid,links={},true,false,nil
    local function clean(pool)
        if type(pool)~="table" then return end
        local kept=0
        for i=1,#pool do
            local id=pool[i]
            if allowed[id]==nil then
                local ok=equipment(id,raid,links and links[id])
                if ok==nil then complete=false end
                allowed[id]=ok~=false
            end
            if allowed[id] then kept=kept+1 pool[kept]=id end
        end
        for i=#pool,kept+1,-1 do pool[i]=nil end
    end
    local function groups(t)
        for _,pool in pairs(t or {}) do clean(pool) end
    end
    for _,d in pairs(sd.dungeons or {}) do
        clean(d.all)
        groups(d.byClass)
        groups(d.bySpec)
        groups(d.bySlot)
        groups(d.byEncounter)
    end
    allowed,raid={},true
    for _,boss in pairs(sd.raids or {}) do
        for diff in pairs(V.EligibleRaidDifficulties) do
            links=boss.linksByDiff and boss.linksByDiff[diff]
            clean(boss[diff])
            groups(boss.byClass and boss.byClass[diff])
            groups(boss.bySpec and boss.bySpec[diff])
        end
    end
    if sd.live and complete then sd.gearFilter=2 end
end
local function selectSource(job)
    local info=state.plan.instances[job.id]
    if info.tier then EJ_SelectTier(info.tier) end
    EJ_SelectInstance(job.id)
    local flex=job.journalDiff==V.Difficulty.RAID_MYTHIC_FLEX
    local diff=job.journalDiff or job.diff
    -- Some single-encounter raids expose loot only at instance scope.
    -- Keep the encounter ID check in read() even for these retries.
    local instanceOnly=flex and job.singleBoss and job.attempt>=7
    if job.diff then EJ_SetDifficulty(diff) end
    if job.boss and not instanceOnly then
        EJ_SelectEncounter(job.boss)
        if flex and job.attempt>=4 then EJ_SetDifficulty(diff) end
    end
    if J.ResetSlotFilter and J.GetSlotFilter and J.SetSlotFilter then J.ResetSlotFilter() end
    EJ_SetLootFilter(0,0)
end
local function bosses(job)
    selectSource(job)
    local current=call(EJ_GetCurrentInstance)
    if positive(current) and current~=job.id then return end
    if job.setup then
        local supported={}
        local p=state.plan
        local info=p.instances[job.id]
        local switchable=info.displayDiff
        if switchable==nil then switchable=select(9,EJ_GetInstanceInfo(job.id)) end
        local check=J.InstanceHasDifficultyID or EJ_IsValidInstanceDifficulty
        for _,diff in ipairs({14,15,16}) do
            local valid=call(check,diff)
            local journalDiff=diff
            if diff==V.Difficulty.RAID_MYTHIC and call(check,V.Difficulty.RAID_MYTHIC_FLEX)==true then
                if valid==true then job.alsoFlex=true
                else journalDiff=V.Difficulty.RAID_MYTHIC_FLEX end
                valid=true
            end
            if valid~=false and (p.why[job.id]~="赛季页" or switchable~=false or valid==true) then
                supported[diff]=journalDiff
            end
        end
        -- Retry a negative result before treating the instance as non-raid.
        if not next(supported) and job.attempt<3 then return end
        state.supported[job.id]=supported
        if not next(supported) then
            if not job.probe then state.data.ignored[job.id]=info.name or tostring(job.id) end
            return {}
        end
    end
    local list={}
    for i=1,80 do
        local name,_,boss,_,_,parent=EJ_GetEncounterInfoByIndex(i,job.id)
        if not name then break end
        if not positive(boss) or (positive(parent) and parent~=job.id) then return end
        list[#list+1]={id=boss,name=name}
    end
    if #list>0 then return list end
end
local function read(job)
    selectSource(job)
    job.reason=nil
    local current=call(EJ_GetCurrentInstance)
    if positive(current) and current~=job.id then job.reason="指南仍在切换副本";return end
    if EJ_GetDifficulty then
        local actual=EJ_GetDifficulty()
        if V.RaidLootDifficulty(actual)~=job.diff then
            job.reason="指南返回难度 "..tostring(actual)
            return
        end
    end
    local p=state.plan
    local valid,all,metadata,tag,link={},{},{},false
    local checkedOwners={}
    local links={}
    local function filtered(class,spec)
        EJ_SetLootFilter(class,spec)
        local set={}
        local n=EJ_GetNumLoot() or 0
        if call(EJ_IsLootListOutOfDate)==true then return end
        if n==0 and class==0 then job.reason="指南未返回掉落" return end
        for i=1,n do
            local info=J.GetLootInfoByIndex(i)
            if not info or not positive(info.itemID) then return end
            local item=info.itemID
            if job.boss and positive(info.encounterID) and info.encounterID~=job.boss then
                job.reason="指南返回其他首领的掉落"
                return
            end
            if class==0 then
                if positive(info.encounterID) and not checkedOwners[info.encounterID] then
                    local _,_,_,_,_,parent=call(EJ_GetEncounterInfo,info.encounterID)
                    if positive(parent) and parent~=job.id then
                        job.reason="指南返回了其他副本的掉落"
                        return
                    end
                    checkedOwners[info.encounterID]=true
                end
                if valid[item]==nil then
                    valid[item]=equipment(item,V.EligibleRaidDifficulties[job.diff],info.link,job.attempt)
                end
                if valid[item]==nil then return end
                metadata[item]=info.encounterID or 0
                if valid[item] and p.display and info.displaySeasonID==p.display then tag=true end
                if valid[item] and type(info.link)=="string" and tonumber(info.link:match("item:(%d+)"))==item then
                    links[item]=info.link
                    link=link or info.link
                end
            elseif valid[item]==nil then return end
            if valid[item] then set[item]=true end
        end
        if call(EJ_IsLootListOutOfDate)==true then return end
        return set
    end
    all=filtered(0,0)
    if not all or (not next(all) and not job.parts) then return end
    local byClass=filtered(p.class,0)
    if not byClass then return end
    local bySpec,matched={},{}
    local signature={table.concat(keys(all),","),table.concat(keys(byClass),",")}
    for _,spec in ipairs(p.specs) do
        local set=filtered(p.class,spec.specID)
        if not set then return end
        merge(matched,set)
        bySpec[spec.specID]=keys(set)
        signature[#signature+1]=table.concat(bySpec[spec.specID],",")
    end
    merge(byClass,matched)
    if not job.boss and (not next(byClass) or not next(matched)) then return end
    local bySlot,byEncounter={},{}
    for id in pairs(all) do
        local key=slots[select(4,C_Item.GetItemInfoInstant(id))]
        if key then bySlot[key]=bySlot[key] or {} table.insert(bySlot[key],id) end
        local boss=metadata[id]
        if boss>0 then byEncounter[boss]=byEncounter[boss] or {} table.insert(byEncounter[boss],id) end
    end
    for _,v in pairs(bySlot) do table.sort(v) end
    return {all=keys(all),byClass={[p.class]=keys(byClass)},bySpec=bySpec,
        bySlot=bySlot,byEncounter=byEncounter,tag=tag,link=link,links=links},table.concat(signature,";")
end

-- Some PTR journals expose loot only after selecting an individual boss.
-- In that case combine complete, stable encounter reads into one dungeon.
local function joinDungeon(parts)
    local sd={all={},bySpec={},byClass={},bySlot={},byEncounter={},links={}}
    local function append(dest,src)
        for _,id in ipairs(src) do dest[id]=true end
    end
    for _,part in ipairs(parts) do
        append(sd.all,part.all)
        for item,link in pairs(part.links) do sd.links[item]=link end
        for _,k in ipairs({"byClass","bySpec","bySlot","byEncounter"}) do
            for id,items in pairs(part[k]) do
                sd[k][id]=sd[k][id] or {}
                append(sd[k][id],items)
            end
        end
    end
    sd.all=keys(sd.all)
    local any=false
    for _,k in ipairs({"byClass","bySpec","bySlot","byEncounter"}) do
        for id,set in pairs(sd[k]) do
            if k=="bySpec" and next(set) then any=true end
            sd[k][id]=keys(set)
        end
    end
    if any then return sd end
end
local function newData(plan)
    return {dungeons={},dungeonInstanceIDs={},raids={},raidInstanceIDs={},raidEncounterCacheIDs={},
        dungeonVoidcacheIDs={},dungeonVoidcacheNames={},raidEncounterCacheNames={},instanceNames={},
        season=plan.season,display=plan.display,rotation=plan.rotation,signature=plan.signature,cache=plan.cache,
        why={},mode=plan.mode,guideOnly=plan.guideOnly,ignored={},ts=time(),live=true}
end
local function accept(job,data)
    local sd,p=state.data,state.plan
    local info=p.instances[job.id]
    sd.instanceNames[job.id]=info.name
    if not job.boss then
        data.mapID=info.mapID
        sd.dungeons[job.id]=data
        sd.dungeonVoidcacheNames[job.id]=info.name
        sd.dungeonInstanceIDs[#sd.dungeonInstanceIDs+1]=job.id
    else
        if job.probe and not data.tag then return end
        sd.raidInstanceIDs[job.id]={mapID=info.mapID}
        sd.why[job.id]=p.why[job.id] or "装备赛季"
        sd.raidEncounterCacheNames[job.boss]=job.name
        local r=sd.raids[job.boss] or {instanceID=job.id,bySpec={},byClass={},bonusByDiff={}}
        r[job.diff]=data.all
        if job.diff==16 then r.mythicJournalID=job.journalDiff end
        r.bySpec[job.diff]=data.bySpec
        r.byClass[job.diff]=data.byClass
        r.bonusByDiff[job.diff]=data.link
        r.linksByDiff=r.linksByDiff or {}
        r.linksByDiff[job.diff]=data.links
        sd.raids[job.boss]=r
    end
end

-- Older XPTR versions cached the outdoor category as a three-difficulty
-- raid. Filter only the generated cache; keep all player history intact.
local function removeOutdoorBossPage(sd)
    local excluded={}
    for id,name in pairs(sd.instanceNames or {}) do
        if outdoorBossPage(name) then excluded[id]=true end
    end
    for id,name in pairs(sd.ignored or {}) do
        if outdoorBossPage(name) then excluded[id]=true end
    end
    for id in pairs(excluded) do
        sd.raidInstanceIDs[id]=nil
        sd.instanceNames[id]=nil
        if sd.ignored then sd.ignored[id]=nil end
        if sd.why then sd.why[id]=nil end
    end
    for boss,data in pairs(sd.raids) do
        if excluded[data.instanceID] then
            sd.raids[boss]=nil
            sd.raidEncounterCacheIDs[boss]=nil
            sd.raidEncounterCacheNames[boss]=nil
        end
    end
end
-- Keep known chest IDs only for the exact bundled rotation. A new
-- rotation must learn its own IDs from observed rolls.
local bundled = V.SeasonData
local function copyList(list)
    local out={}
    for i,item in ipairs(list) do out[i]=item end
    return out
end
local function seedFlexPools(sd)
    if sd.season~=18 or not bundled.raids then return end
    local class=V.SpecInfo.GetPlayerClassID()
    for boss,instance in pairs({[2849]=1317,[2896]=1324}) do
        local r,src=sd.raids[boss],bundled.raids[boss]
        if r and not r[16] and r.instanceID==instance and src and src.instanceID==instance
            and src[16] and src.byClass[16][class] then
            r[16]=copyList(src[16])
            r.byClass[16]={[class]=copyList(src.byClass[16][class])}
            r.bySpec[16]={}
            for _,spec in ipairs(V.SpecInfo.GetPlayerSpecs()) do
                local items=src.bySpec[16][spec.specID]
                if items then r.bySpec[16][spec.specID]=copyList(items) end
            end
            r.bonusByDiff[16]=src.bonusByDiff[16]
            if r.linksByDiff then r.linksByDiff[16]=nil end
            r.mythicJournalID=V.Difficulty.RAID_MYTHIC_FLEX
            r.mythicFallback=true
        end
    end
end
local function seedChests(sd)
    if not bundled or not bundled.dungeonInstanceIDs or not sd.rotation then return end
    local ids={}
    for i,id in ipairs(bundled.dungeonInstanceIDs) do ids[i]=id end
    table.sort(ids)
    if #ids==0 or table.concat(ids,",")~=sd.rotation then return end
    seedFlexPools(sd)
    for id,cache in pairs(bundled.dungeonVoidcacheIDs or {}) do
        if sd.dungeons[id] and not sd.dungeonVoidcacheIDs[id] then sd.dungeonVoidcacheIDs[id]=cache end
    end
    for id,cache in pairs(bundled.raidEncounterCacheIDs or {}) do
        if sd.raids[id] and not sd.raidEncounterCacheIDs[id] then sd.raidEncounterCacheIDs[id]=cache end
    end
end
local function bind(sd)
    seedChests(sd)
    removeOutdoorBossPage(sd)
    V.SeasonData=sd
    V.DungeonVoidcacheIDs=sd.dungeonVoidcacheIDs
    V.RaidEncounterCacheIDs=sd.raidEncounterCacheIDs
    if V.BonusRollConfirm and V.BonusRollConfirm.InvalidateMap then V.BonusRollConfirm.InvalidateMap() end
    L.InvalidateCache()
end
local function publish(sd,class)
    if V.Panel and V.Panel.ClearContext then V.Panel.ClearContext() end
    local old=V.SeasonData
    for _,e in ipairs(V.Data.GetBonusRollLog()) do
        if not e.savedSource and not e.archived then
            local kind,id=V.Detection.Resolve(e)
            if kind then
                local names=kind=="RAID" and old.raidEncounterCacheNames or old.dungeonVoidcacheNames
                e.savedKind,e.savedID,e.savedSource=kind,id,names and names[id]
            end
        end
    end
    if old and old.live and old.rotation==sd.rotation and old.season==sd.season then
        for id,c in pairs(old.dungeonVoidcacheIDs) do if sd.dungeons[id] then sd.dungeonVoidcacheIDs[id]=c end end
        for id,c in pairs(old.raidEncounterCacheIDs) do if sd.raids[id] then sd.raidEncounterCacheIDs[id]=c end end
    end
    if L.CancelWarm then L.CancelWarm() end
    bind(sd)
    L.BuildSeasonFilter()
    V.SyncSeason()
    store()[class]=sd
    V.History.Changed()
    L.WarmCache()
end

local function summary(sd)
    local n=0
    for _,r in pairs(sd.raids) do for _,d in ipairs({14,15,16}) do if r[d] then n=n+1 end end end
    return ("%d 个地下城，%d 个团本，%d 个首领，%d 组首领难度"):format(
        #sd.dungeonInstanceIDs,count(sd.raidInstanceIDs),count(sd.raids),n)
end
function A.Status()
    local sd=V.SeasonData
    local progress=state and ("  "..math.min(state.pos,#state.jobs).."/"..#state.jobs) or ""
    printV(A.status..progress)
    local pending=state and state.plan or A.lastPlan
    local extra=pending and pending.guideOnly or sd.guideOnly
    if extra and #extra>0 then
        printV(("钥石地图 %d 个。只在指南中出现，未纳入大秘境：%s"):format(
            pending and #pending.ids or #sd.dungeonInstanceIDs,table.concat(extra,"、")))
    end
    printV((sd.live and ("动态数据 · "..sd.mode.." · 赛季 "..tostring(sd.season or sd.display or "未公布")) or
        "内置备用数据").."  "..summary(sd))
    local names={}
    for _,id in ipairs(sd.dungeonInstanceIDs) do names[#names+1]=(sd.dungeonVoidcacheNames[id] or tostring(id))..
        "("..#sd.dungeons[id].all..")" end
    printV("地下城及装备数  "..table.concat(names,"、"))
    for _,id in ipairs(keys(sd.raidInstanceIDs)) do
        local bosses,diffs,fallback=0,{},false
        for _,r in pairs(sd.raids) do
            if r.instanceID==id then
                bosses=bosses+1
                fallback=fallback or r.mythicFallback
                for d=14,16 do if r[d] then diffs[d]=d==16 and r.mythicJournalID or d end end
            end
        end
        local labels={}
        for d=14,16 do
            if diffs[d] then
                labels[#labels+1]=diffs[d]==V.Difficulty.RAID_MYTHIC_FLEX and
                    (fallback and "弹性史诗（内置）" or "弹性史诗") or ({[14]="普通",[15]="英雄",[16]="史诗"})[d]
            end
        end
        printV("团本  "..(sd.instanceNames and sd.instanceNames[id] or call(EJ_GetInstanceInfo,id) or tostring(id))..
            "  "..(sd.why and sd.why[id] or "旧表").."  "..bosses.." 首领  "..table.concat(labels,"/"))
    end
    for boss,reason in pairs(sd.flexFailures or {}) do
        printV((sd.raidEncounterCacheNames[boss] or tostring(boss)).."  弹性史诗  "..reason)
    end
    for _,name in pairs(sd.ignored or {}) do printV("未检测到团本难度，已跳过  "..name) end
    printV(("已匹配宝箱  地下城 %d/%d，首领 %d/%d。未匹配时仍可查看指南掉落估算。"):format(
        count(V.DungeonVoidcacheIDs),#sd.dungeonInstanceIDs,count(V.RaidEncounterCacheIDs),count(sd.raids)))
    printV("/vca refresh 重新读取，/vca addraid 补充当前指南团本。")
end

local schedule
local function fail(reason)
    state=nil
    A.status=reason.."，保留上次数据"
    local db=_G[V.GLOBAL_DB_NAME]
    if db then db.ptrLastRead={timestamp=time(),status=A.status} end
    tries=(tries or 0)+1
    if tries<4 then schedule(tries*6)
    else
        force,waiting,pendingUpdate=false,false,false
        printV(A.status.."。输入 /vca refresh 重试。")
    end
end
local function finish()
    local s=state
    local sd,p=s.data,s.plan
    if #sd.dungeonInstanceIDs~=#p.ids then return fail("地下城掉落表不完整") end
    local old=V.SeasonData
    -- Keep verified raid difficulties during a partial re-read of this rotation.
    if old.live and old.rotation==sd.rotation and old.season==sd.season then
        for boss,r in pairs(old.raids) do
            local id=r.instanceID
            local allowed=s.supported[id]
            if not outdoorBossPage(old.instanceNames[id]) and (not allowed or next(allowed)) and
                (p.raids[id] or not next(p.raids) or old.why[id]=="手动") then
                local cur=sd.raids[boss] or {instanceID=id,bySpec={},byClass={},bonusByDiff={}}
                for _,diff in ipairs({14,15,16}) do
                    local previousID=diff==16 and r.mythicJournalID or diff
                    if not cur[diff] and r[diff] and not (diff==16 and r.mythicFallback)
                        and (not allowed or allowed[diff]==previousID) then
                        if diff==16 then cur.mythicJournalID=previousID end
                        cur[diff],cur.bySpec[diff],cur.byClass[diff],cur.bonusByDiff[diff]=
                    r[diff],r.bySpec[diff],r.byClass[diff],r.bonusByDiff[diff]
                    cur.linksByDiff=cur.linksByDiff or {}
                    cur.linksByDiff[diff]=r.linksByDiff and r.linksByDiff[diff]
                    end
                end
                if cur[14] or cur[15] or cur[16] then
                    sd.raids[boss]=cur
                    sd.raidInstanceIDs[id]=sd.raidInstanceIDs[id] or old.raidInstanceIDs[id]
                    sd.instanceNames[id]=sd.instanceNames[id] or old.instanceNames[id]
                    sd.raidEncounterCacheNames[boss]=sd.raidEncounterCacheNames[boss] or old.raidEncounterCacheNames[boss]
                    sd.why[id]=sd.why[id] or old.why[id]
                end
            end
        end
    end
    local invalid=invalidPools(sd)
    if invalid or (next(p.raids) and not next(sd.raids)) then
        return fail(invalid or "团本首领列表尚未就绪")
    end
    if count(sd.raids)==0 or s.skipped>0 then sd.incomplete=true end
    sd.cache.flexRecovery=true
    publish(sd,p.class)
    A.status="已更新"..scanNote(sd)
    _G[V.GLOBAL_DB_NAME].ptrLastRead={timestamp=time(),status=A.status,signature=sd.signature,counts=summary(sd)}
    state=nil
    force,waiting,pendingUpdate,tries=false,false,false,0
    printV(A.status.."  "..summary(sd).."。输入 /vca season 查看。")
end
local function push(job) state.jobs[#state.jobs+1]=job end
local function step()
    local s=state
    if not s then return end
    local j=s.jobs[s.pos]
    if not j then return finish() end
    A.status="正在读取 "..(s.plan.instances[j.id].name or tostring(j.id))
    j.attempt=(j.attempt or 0)+1
    local done=false
    if j.setup then
        local list=journal(function() return bosses(j) end)
        if list then
            for _,boss in ipairs(list) do
                for _,diff in ipairs(keys(s.supported[j.id])) do
                    push({id=j.id,boss=boss.id,name=boss.name,diff=diff,
                          journalDiff=s.supported[j.id][diff],singleBoss=#list==1,probe=j.probe,
                          alsoFlex=diff==16 and j.alsoFlex})
                end
            end
            done=true
        end
    else
        local data,sig=journal(function() return read(j) end)
        if data then
            -- Loot IDs can settle before the journal supplies the annotated links.
            j.links=j.links or {}
            for item,link in pairs(data.links) do j.links[item]=link end
            local missing=false
            for _,item in ipairs(data.all) do
                data.links[item]=j.links[item]
                if not data.links[item] then missing=true end
            end
            if missing and j.attempt<3 then sig=nil end
        end
        if data and sig and sig==j.last then
            if j.parts then
                j.parts[#j.parts+1]=data
                if #j.parts==j.total then
                    local combined=joinDungeon(j.parts)
                    if not combined then return fail("未读到专精掉落列表") end
                    accept({id=j.id},combined)
                end
            else
                accept(j,data)
            end
            done=true
        end
        j.last=sig
    end
    if not done and j.diff==23 and not j.boss and j.attempt==8 then
        local list=journal(function() return bosses(j) end)
        if list then
            local parts={}
            for index,b in ipairs(list) do
                table.insert(s.jobs,s.pos+index,{id=j.id,diff=23,boss=b.id,parts=parts,total=#list})
            end
            done=true
        end
    end
    local flex=j.journalDiff==V.Difficulty.RAID_MYTHIC_FLEX
    if not done and j.attempt>=(flex and 11 or j.probe and 4 or j.diff==23 and 16 or 7) then
        if j.diff==23 then return fail(A.status.." 时未获取稳定的装备列表") end
        if j.alsoFlex then
            j.journalDiff=V.Difficulty.RAID_MYTHIC_FLEX
            s.supported[j.id][16]=j.journalDiff
            j.alsoFlex,j.attempt,j.links,j.last=nil,0,nil,nil
            return .12
        end
        if flex and not j.probe then
            s.data.flexFailures=s.data.flexFailures or {}
            s.data.flexFailures[j.boss]=j.reason or "掉落或专精数据未稳定"
        end
        if not j.probe then s.skipped=s.skipped+1 end
        done=true
    end
    if done then s.pos=s.pos+1 end
    return done and .035 or .12
end
local function start()
    if not entered or cacheHit() then return end
    if V.VoidcacheScan.IsRunning() or V.VoidcacheScan.IsRaidRunning() then
        A.status="等待宝箱扫描结束"
        return 1
    end
    if not safe() then waiting=true A.status="等待离开副本、战斗并关闭冒险指南" return end
    waiting=false
    if pendingUpdate then
        pendingUpdate=false
        local check=journal(discover)
        if not check or not state or check.signature~=state.plan.signature then state=nil lastList=nil end
    end
    if state then return step() end
    local plan,reason=journal(discover)
    if not plan then lastList=nil A.lastPlan=nil return fail(reason) end
    A.lastPlan={ids=plan.ids,guideOnly=plan.guideOnly}
    if lastList~=plan.signature then lastList=plan.signature return 1.2 end
    state={plan=plan,data=newData(plan),jobs={},pos=1,skipped=0,supported={}}
    if not force and (tries or 0)==0 then printV("正在核对当季副本和掉落，输入 /vca season 可查看进度。") end
    for _,id in ipairs(plan.ids) do push({id=id,diff=23}) end
    for _,id in ipairs(keys(plan.raids)) do push({id=id,setup=true}) end
    if plan.display and (not next(plan.raids) or extraRaid) then
        -- In the absence of a dedicated season page or vault data, accept
        -- only drops whose displaySeasonID matches the active UI season.
        for _,id in ipairs(keys(plan.recent)) do
            if not plan.raids[id] then push({id=id,setup=true,probe=true}) end
        end
    end
    return .05
end
schedule=function(delay)
    if scheduled then return end
    scheduled=true
    C_Timer.After(delay or 0,function()
        scheduled=false
        local ok,result=pcall(start)
        if not ok then fail("读取失败 "..tostring(result))
        elseif type(result)=="number" then schedule(result) end
    end)
end
function A.Refresh(pin)
    if pin then
        local id=EncounterJournal and EncounterJournal.instanceID
        if not positive(id) then id=call(EJ_GetCurrentInstance) or lastInstance end
        if not (positive(id) and EncounterJournal and EncounterJournal:IsShown() and call(EJ_InstanceIsRaid)) then
            return printV("请先在冒险指南打开需要补充的团本。")
        end
        if outdoorBossPage(call(EJ_GetInstanceInfo,id)) then
            return printV("已排除世界首领。")
        end
        extraRaid=id
    end
    state,tries,force,lastList,pendingUpdate=nil,0,true,nil,false
    A.status="已请求手动刷新"
    requestMaps()
    printV("已请求刷新。请在副本外脱战并关闭冒险指南，完成后自动生效。")
    schedule(.3)
end
function A.Load()
    if not _G[V.GLOBAL_DB_NAME] then return end
    local class=V.SpecInfo.GetPlayerClassID()
    local sd=store()[class]
    if sd and sd.live and invalidPools(sd) then return end
    if sd and sd.live and sd.dungeonInstanceIDs and #sd.dungeonInstanceIDs>0 and
       sd.dungeons and sd.raids and sd.raidInstanceIDs and sd.instanceNames and
       sd.dungeonVoidcacheIDs and sd.raidEncounterCacheIDs and sd.dungeonVoidcacheNames and sd.raidEncounterCacheNames then
        for _,id in ipairs(sd.dungeonInstanceIDs) do
            local d=sd.dungeons[id]
            if not (d and d.all and #d.all>0 and d.byClass and d.bySpec) then return end
        end
        bind(sd)
        A.status="已加载上次动态数据"
    end
end

-- A new box can be recognized before its first roll using the live map
-- (dungeons) or a unique exact boss suffix within that raid. Only a matching
-- actual reward may teach a permanent box id.
function A.PromptSource(entry)
    local sd=V.SeasonData
    if not sd.live or not entry or not positive(entry.displayItemID) then return end
    local name,kind,diff,_,_,_,_,map=GetInstanceInfo()
    if kind=="raid" then diff=V.RaidLootDifficulty(diff) end
    if kind=="party" and entry.itemContext==16 then
        local id=L.GetSeasonDungeonByInstanceID(map) or L.GetSeasonDungeonByName(name)
        if id then
            local level=entry.treasureContextLevel
            if not positive(level) then level=call(C_ChallengeMode and C_ChallengeMode.GetActiveKeystoneInfo) end
            return {sourceType="MYTHIC_PLUS",sourceID=id,difficultyID=23,keyLevel=positive(level) and level or nil}
        end
    elseif kind=="raid" and ({[3]=14,[5]=15,[6]=16})[entry.itemContext]==diff then
        local raid=L.GetSeasonRaidByMapID(map) or L.GetSeasonRaidByName(name)
        local title=call(C_Item.GetItemNameByID,entry.displayItemID)
        if not raid or not title then return end
        local suffix=normalize(title:gsub("：",":"):match("([^:]+)$"))
        if suffix=="" then return end
        local match
        for id,r in pairs(sd.raids) do
            if r.instanceID==raid and r[diff] and normalize(sd.raidEncounterCacheNames[id])==suffix then
                if match then return end
                match=id
            end
        end
        if match then return {sourceType="RAID",sourceID=match,difficultyID=diff} end
    end
end
function A.Learn(e,cache)
    local sd=V.SeasonData
    if not sd.live or not positive(cache) or not e.applied then return end
    local map=e.sourceType=="RAID" and sd.raidEncounterCacheIDs or sd.dungeonVoidcacheIDs
    for _,m in ipairs({sd.raidEncounterCacheIDs,sd.dungeonVoidcacheIDs}) do
        for id,c in pairs(m) do if cache==c and (id~=e.sourceID or m~=map) then return end end
    end
    map[e.sourceID]=cache
    if V.BonusRollConfirm and V.BonusRollConfirm.InvalidateMap then V.BonusRollConfirm.InvalidateMap() end
end
for _,event in ipairs({"PLAYER_LOGIN","PLAYER_ENTERING_WORLD","PLAYER_REGEN_ENABLED","CHALLENGE_MODE_MAPS_UPDATE"}) do
    frame:RegisterEvent(event)
end
frame:SetScript("OnEvent",function(_,event)
    if event=="PLAYER_LOGIN" then
        A.Load()
    elseif event=="PLAYER_ENTERING_WORLD" then
        if EncounterJournal and not hooked then
            hooked=true
            EncounterJournal:HookScript("OnHide",function() if waiting then schedule(.5) end end)
        end
        if not entered then
            entered=true
            if not force and not cacheHit() then requestMaps() end
            -- The season ID can arrive slightly after PLAYER_LOGIN.
            schedule(2)
        elseif waiting or (not state and not force and not cacheHit() and (tries or 0)<4) then
            schedule(.6)
        end
    elseif entered and event=="CHALLENGE_MODE_MAPS_UPDATE" then
        if cacheHit() then return end
        if state then pendingUpdate=true end
        tries=0
        schedule(1)
    elseif entered and waiting then schedule(.6) end
end)

