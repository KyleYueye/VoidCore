-- VoidCore: Probability
-- Calculates Nebulous Voidcore drop probability for each player spec.
--
-- How probability works:
--   The Voidcore grants one RANDOM item from the pool that matches your loot
--   spec.  Once an item is received it is removed from the pool for that
--   difficulty.  Therefore:
--
--     odds of any specific desired item  =  1 / remaining_pool_size
--
--   A smaller pool is better when you are chasing a specific piece.
--
-- This module exposes two numbers per spec:
--   baseOdds      – 1 / total items for this spec (no accounting for obtained)
--   remainingOdds – 1 / items NOT yet obtained (the live, actionable number)
local _, VCA = ...

VCA.Probability = {}
local Probability = VCA.Probability

-- Count distinct drops for this loot spec. Only unclaimed drops contribute
-- to either side of the live fraction. Keep original totals for UI state.
function Probability.CountPool(kind,id,diff,classID,specID,tier,selected,specs)
    local pool = VCA.LootPool.GetItemsForSpec(kind,id,diff,classID,specID)
    specs = specs or VCA.SpecInfo.GetPlayerSpecs()
    local available = {}
    local total,left,targets,hits = 0,0,0,0
    for _,item in ipairs(pool or {}) do
        if available[item] == nil then
            local wanted = selected and selected[item]
            total = total + 1
            if wanted then targets = targets + 1 end
            available[item] = not VCA.Data.IsObtainedForRoll(kind,id,diff,item,tier,specs)
            if available[item] then
                left = left + 1
                if wanted then hits = hits + 1 end
            end
        end
    end
    return {
        specID = specID, available = available,
        baseCount = total, remainingCount = left,
        matchCount = targets, matchRemainingCount = hits,
        baseOdds = total > 0 and 1 / total or 0,
        remainingOdds = left > 0 and 1 / left or 0,
        selectedOdds = left > 0 and hits / left or 0,
        allObtained = total > 0 and left == 0,
        noItems = total == 0
    }
end

-- With a selection, callers expect counts and completion for the targets.
function Probability.CalculateForSpec(kind,id,diff,classID,specID,tier,selected)
    local stats = Probability.CountPool(kind,id,diff,classID,specID,tier,selected)
    if selected then
        stats.baseOdds = stats.baseCount > 0 and stats.matchCount / stats.baseCount or 0
        stats.baseCount = stats.matchCount
        stats.remainingCount = stats.matchRemainingCount
        stats.remainingOdds = stats.selectedOdds
        stats.allObtained = stats.matchCount > 0 and stats.matchRemainingCount == 0
        stats.noItems = stats.matchCount == 0
    end
    return stats
end

-- ── Ranking ───────────────────────────────────────────────────────────────────

-- Ranks a list of specs by probability (best first = smallest remaining pool).
--
-- Sort order:
--   1. Specs with remaining items come before fully-obtained specs.
--   2. Among specs with remaining items: smaller remainingCount is better.
--   3. Tiebreak: smaller baseCount, then specID for stability.
--   4. Specs with NO eligible items (noItems) are always last.
--
-- specs        : array from VCA.SpecInfo.GetPlayerSpecs()
-- sourceType, sourceID, difficultyID : source to evaluate
--
-- Returns: sorted array.  Each entry is the table from CalculateForSpec, plus:
--   { specName, specIcon, specRole, specIndex, rank }
-- isHighTier: nil = no tier filter, true = key >= 10, false = key < 10
function Probability.RankSpecs(specs, sourceType, sourceID, difficultyID, isHighTier)
    local results = {}
    for _, spec in ipairs(specs) do
        local data = Probability.CalculateForSpec(sourceType, sourceID, difficultyID, spec.classID, spec.specID,
            isHighTier)
        data.specName = spec.name
        data.specIcon = spec.icon
        data.specRole = spec.role
        data.specIndex = spec.specIndex
        results[#results + 1] = data
    end

    table.sort(results, function(a, b)
        -- Specs with no eligible items drop to the very bottom.
        if a.noItems ~= b.noItems then
            return not a.noItems
        end
        -- Fully-obtained specs come after those with items remaining.
        if a.allObtained ~= b.allObtained then
            return not a.allObtained
        end
        -- Smaller remaining pool = better odds = ranks higher.
        if a.remainingCount ~= b.remainingCount then
            return a.remainingCount < b.remainingCount
        end
        -- Tiebreak by base pool size then spec ID for a stable sort.
        if a.baseCount ~= b.baseCount then
            return a.baseCount < b.baseCount
        end
        return a.specID < b.specID
    end)

    for i, result in ipairs(results) do
        result.rank = i
    end

    return results
end

-- Convenience: rank all specs of the current player for a given source.
-- isHighTier: nil = no tier filter, true = key >= 10, false = key < 10
function Probability.RankCurrentPlayerSpecs(sourceType, sourceID, difficultyID, isHighTier)
    local specs = VCA.SpecInfo.GetPlayerSpecs()
    return Probability.RankSpecs(specs, sourceType, sourceID, difficultyID, isHighTier)
end

-- Rank by unclaimed favorites divided by unclaimed eligible drops.
-- Keep full-pool sizes separate from favorite counts in ranking rows.
function Probability.RankCurrentPlayerSpecsForItems(itemIDs, sourceType, sourceID, difficultyID, isHighTier)
    local specs = VCA.SpecInfo.GetPlayerSpecs()

    local selectedSet = {}
    for _, id in ipairs(itemIDs) do
        selectedSet[id] = true
    end

    local results = {}
    for _, spec in ipairs(specs) do
        local stats = Probability.CountPool(sourceType,sourceID,difficultyID,spec.classID,
            spec.specID,isHighTier,selectedSet,specs)
        stats.specName = spec.name
        stats.specIcon = spec.icon
        stats.specRole = spec.role
        stats.specIndex = spec.specIndex
        stats.noItems = stats.matchCount == 0
        results[#results + 1] = stats
    end

    table.sort(results, function(a, b)
        if a.selectedOdds ~= b.selectedOdds then return a.selectedOdds > b.selectedOdds end
        if a.matchRemainingCount ~= b.matchRemainingCount then return a.matchRemainingCount > b.matchRemainingCount end
        if a.noItems ~= b.noItems then
            return not a.noItems
        end
        if a.allObtained ~= b.allObtained then
            return not a.allObtained
        end
        -- Smaller remaining pool = higher drop chance = ranks higher.
        if a.remainingCount ~= b.remainingCount then
            return a.remainingCount < b.remainingCount
        end
        if a.baseCount ~= b.baseCount then
            return a.baseCount < b.baseCount
        end
        return a.specID < b.specID
    end)

    for i, r in ipairs(results) do
        r.rank = i
    end
    return results
end

-- ── Voidcore cost helper ──────────────────────────────────────────────────────

-- Returns the number of Nebulous Voidcores required for one roll at sourceType.
function Probability.GetVoidcoreCost(sourceType)
    if sourceType == VCA.ContentType.RAID then
        return VCA.VoidcoreCost.RAID
    end
    return VCA.VoidcoreCost.MYTHIC_PLUS
end
