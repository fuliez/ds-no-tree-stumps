local ACTIONS = GLOBAL.ACTIONS
local GetPlayer = GLOBAL.GetPlayer
local RemovePhysicsColliders = GLOBAL.RemovePhysicsColliders
local getmetatable = GLOBAL.getmetatable
local pcall = GLOBAL.pcall
local type = GLOBAL.type

-- 读取 Mod 配置项
local DROP_TIMING = GetModConfigData("drop_timing") or "instant"
local INCLUDE_EXTERNAL_FORCES = GetModConfigData("include_external_forces")
if INCLUDE_EXTERNAL_FORCES == nil then
    INCLUDE_EXTERNAL_FORCES = true
end
local INCLUDE_TUBERTREE = GetModConfigData("include_tubertree")
if INCLUDE_TUBERTREE == nil then
    INCLUDE_TUBERTREE = true
end

-- 判断是否应该响应此次砍伐/推倒来源
local function ShouldHandleWorker(worker)
    if INCLUDE_EXTERNAL_FORCES then
        return true
    end
    local player = GetPlayer and GetPlayer() or nil
    return player ~= nil and worker == player
end

-- 判断实体当前是否处于“已转变为可挖掘树桩”的状态
-- 兼容标准树（stump 标签 + ACTIONS.DIG）以及洞穴香蕉树（inst.stump = true + ACTIONS.DIG）
-- 天然排除烧焦树（无 workable）和海难红树林（无 ACTIONS.DIG，需保留再生）
local function IsDiggableStump(inst)
    if inst == nil or not inst:IsValid() then
        return false
    end
    if inst._nostump_handled then
        return false
    end
    if inst:HasTag("burnt") then
        return false
    end
    if not (inst:HasTag("stump") or inst.stump == true) then
        return false
    end
    local workable = inst.components and inst.components.workable or nil
    if workable == nil or workable:GetWorkAction() ~= ACTIONS.DIG then
        return false
    end
    return workable.onfinish ~= nil or workable.onwork ~= nil
end

-- 安全执行树桩原版挖掘回调（复用原版掉落逻辑，自动适配木头/活木/软木/块茎/哈姆雷特寻宝奖励）
-- keep_entity = true 时临时屏蔽 inst.Remove，以保留倒下动画与震屏效果
local function InvokeDigCallbacks(inst, worker, onwork, onfinish, keep_entity)
    if inst == nil or not inst:IsValid() or inst._nostump_dropped then
        return
    end
    inst._nostump_dropped = true

    local removed_by_dig = false
    local old_remove = inst.Remove

    if keep_entity then
        inst.Remove = function()
            removed_by_dig = true
        end
    else
        inst.Remove = function(...)
            removed_by_dig = true
            if old_remove then
                return old_remove(...)
            end
        end
    end

    -- 兼容洞穴香蕉树（将挖掘逻辑写在 onwork 中，而 onfinish 仍残留旧的 chopped 回调）
    if onwork ~= nil then
        pcall(onwork, inst, worker, 0)
    end
    if onfinish ~= nil and not removed_by_dig and inst:IsValid() then
        pcall(onfinish, inst, worker)
    end

    -- 无论回调是否异常，务必还原 inst.Remove
    if inst:IsValid() then
        inst.Remove = old_remove
    end
end

-- 核心处理：在树倒下转变为树桩的瞬间接管树桩，掉出产物并在倒下动画播完后彻底清除实体
local function TryAutoRemoveStump(inst, worker)
    if not IsDiggableStump(inst) then
        return
    end

    inst._nostump_handled = true

    local workable = inst.components.workable
    local dig_onwork = workable.onwork
    local dig_onfinish = workable.onfinish

    -- 1. 立即剥离树桩的交互、碰撞、燃烧与小地图图标，防止动画期间被二次挖掘、点燃或残留图标
    inst:RemoveComponent("workable")
    if inst.components.burnable then
        inst:RemoveComponent("burnable")
    end
    if inst.components.propagator then
        inst:RemoveComponent("propagator")
    end
    if inst.components.inspectable then
        inst:RemoveComponent("inspectable")
    end
    if RemovePhysicsColliders then
        RemovePhysicsColliders(inst)
    end
    if inst.MiniMapEntity then
        inst.MiniMapEntity:SetIcon("")
    end
    inst:AddTag("NOCLICK")

    -- 防止动画播放期间存盘退出后残留幽灵树桩
    inst.persists = false

    -- 2. 按配置决定掉落时机
    if DROP_TIMING == "instant" then
        -- 倒下瞬间立刻弹出树桩木头/产物，实体保留至倒下动画结束
        InvokeDigCallbacks(inst, worker, dig_onwork, dig_onfinish, true)
    end

    -- 3. 倒下动画结束、实体休眠或超时兜底时彻底移除实体
    local cleaned = false
    local function CleanupEntity()
        if cleaned then
            return
        end
        cleaned = true

        if inst._nostump_cleanup_task then
            inst._nostump_cleanup_task:Cancel()
            inst._nostump_cleanup_task = nil
        end

        if inst == nil or not inst:IsValid() then
            return
        end

        if DROP_TIMING == "after_fall" and not inst._nostump_dropped then
            InvokeDigCallbacks(inst, worker, dig_onwork, dig_onfinish, false)
        end

        if inst:IsValid() then
            inst:Remove()
        end
    end

    inst:ListenForEvent("animover", CleanupEntity)
    inst:ListenForEvent("entitysleep", CleanupEntity)
    -- 1.8s 兜底（短于原版 2s 移除 NOCLICK 的任务，确保绝不泄漏实体或恢复可点击状态）
    inst._nostump_cleanup_task = inst:DoTaskInTime(1.8, CleanupEntity)
end

-- ============================================================================
-- 入口 1：拦截 Workable:WorkedBy（类原型仅包装一次，零额外闭包开销）
-- 覆盖所有斧头砍伐、伍迪海狸啃伐、Boss/火药/大炮/老钟/激光等 Destroy 推倒的树木
-- 含常青树、桦树、活木树、针刺树、蘑菇树、洞穴香蕉树、丛林树、棕榈树、利爪棕榈、雨林树、蜘蛛猴树、茶树及第三方 Mod 树木
-- ============================================================================
AddComponentPostInit("workable", function(self)
    local mt = getmetatable(self)
    if mt == nil or mt._nostump_hooked or type(mt.WorkedBy) ~= "function" then
        return
    end
    mt._nostump_hooked = true

    local old_workedby = mt.WorkedBy
    mt.WorkedBy = function(cmp, worker, numworks)
        local inst = cmp.inst
        local was_chop = inst ~= nil and cmp:GetWorkAction() == ACTIONS.CHOP
        local was_stump = inst ~= nil and (inst:HasTag("stump") or inst.stump == true)

        old_workedby(cmp, worker, numworks)

        if was_chop and not was_stump and inst ~= nil and inst:IsValid() then
            if ShouldHandleWorker(worker) then
                TryAutoRemoveStump(inst, worker)
            end
        end
    end
end)

-- ============================================================================
-- 入口 2（可选）：拦截海难/哈姆雷特的飓风吹倒（BlowInWindGust）
-- 飓风吹倒树木时直接调用 chop_down_tree，不经过 Workable:WorkedBy
-- ============================================================================
if INCLUDE_EXTERNAL_FORCES then
    AddComponentPostInit("blowinwindgust", function(self)
        local mt = getmetatable(self)
        if mt == nil or mt._nostump_hooked or type(mt.SetDestroyFn) ~= "function" then
            return
        end
        mt._nostump_hooked = true

        local old_setdestroyfn = mt.SetDestroyFn
        mt.SetDestroyFn = function(cmp, fn)
            if type(fn) == "function" then
                local wrapped = function(inst, ...)
                    local was_stump = inst ~= nil and (inst:HasTag("stump") or inst.stump == true)
                    local ret = fn(inst, ...)
                    if not was_stump and inst ~= nil and inst:IsValid() then
                        local player = GetPlayer and GetPlayer() or nil
                        TryAutoRemoveStump(inst, player)
                    end
                    return ret
                end
                return old_setdestroyfn(cmp, wrapped)
            end
            return old_setdestroyfn(cmp, fn)
        end
    end)
end

-- ============================================================================
-- 入口 3（可选）：适配哈姆雷特块茎树（使用砍刀 Hackable 砍倒，非 Workable）
-- 采用严格白名单，绝不误伤竹子、藤蔓等砍完需要铲子移植的植物
-- ============================================================================
if INCLUDE_TUBERTREE then
    local tubertree_prefabs = {
        "tubertree",
        "tubertree_short",
        "tubertree_tall",
    }

    for _, prefab_name in ipairs(tubertree_prefabs) do
        AddPrefabPostInit(prefab_name, function(inst)
            inst:ListenForEvent("hacked", function(tree, data)
                local hacker = data and data.hacker or nil
                if not ShouldHandleWorker(hacker) then
                    return
                end
                if IsDiggableStump(tree) then
                    TryAutoRemoveStump(tree, hacker)
                else
                    tree:DoTaskInTime(0, function(t)
                        if t ~= nil and t:IsValid() and IsDiggableStump(t) then
                            TryAutoRemoveStump(t, hacker)
                        end
                    end)
                end
            end)
        end)
    end
end
