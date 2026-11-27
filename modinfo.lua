name = "砍树无树桩 (No Tree Stumps)"
description = "砍倒树木后不再留下树桩，树桩的木头（或活木、软木、块茎等对应产物）会自动掉落出来，同时保留完整的树木倒下动画。\n\n兼容版本：饥荒本体、巨人国（RoG）、海难（SW）、哈姆雷特（Hamlet），自动保留海难红树林再生机制与哈姆雷特寻宝奖励。"
author = "fuliez"
version = "1.0.0"
forumthread = ""

-- 饥荒单机版（含 WeGame / Steam 全 DLC）固定为 API Version 6
api_version = 6

dont_starve_compatible = true
reign_of_giants_compatible = true
shipwrecked_compatible = true
hamlet_compatible = true

icon_atlas = "modicon.xml"
icon = "modicon.tex"

configuration_options =
{
    {
        name = "drop_timing",
        label = "树桩产物掉落时机",
        options =
        {
            { description = "倒下瞬间（推荐）", data = "instant" },
            { description = "倒下动画结束后", data = "after_fall" },
        },
        default = "instant",
    },
    {
        name = "include_external_forces",
        label = "包含外力推倒/风吹倒",
        options =
        {
            { description = "开启（含Boss/爆炸/飓风）", data = true },
            { description = "仅限玩家主动砍伐", data = false },
        },
        default = true,
    },
    {
        name = "include_tubertree",
        label = "包含哈姆雷特块茎树",
        options =
        {
            { description = "开启（砍倒自动掉块茎）", data = true },
            { description = "关闭（保留块茎树桩）", data = false },
        },
        default = true,
    },
}
