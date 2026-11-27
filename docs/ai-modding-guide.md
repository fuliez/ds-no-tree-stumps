# 使用 AI 制作《饥荒：单机版》Mod 全流程实战指南

> 本文完整复盘了「砍树无树桩（No Tree Stumps）」Mod 在 **WeGame《饥荒：单机版》** 下的从 0 到 1 制作过程，并提炼出可直接复用的 **AI 协作工作流、防坑清单、KTEX 图标转换脚本与提示词模板**。
> 下次准备用 AI 制作新 Mod 时，可以直接让 AI 先阅读本文档，以跳过 90% 的踩坑成本。

---

## 一、总览：AI 制作饥荒单机版 Mod 的 6 步标准工作流

```text
Step 1: 核对本地游戏环境与 Mod API（严禁轻信网传教程！）
  ↓
Step 2: 直接扫描并通读本地 data/ 全 DLC 游戏源码，列出所有边界条件
  ↓
Step 3: 输出详尽规划（架构设计 + 防 Bug 清单 + 配置项），人工确认关键决策
  ↓
Step 4: 初始化 Git & 创建 GitHub 仓库，先建立版本管理基线
  ↓
Step 5: 编写 modinfo.lua / modmain.lua / README.md 并做静态校验与游戏实测
  ↓
Step 6: 制作饥荒手绘风格图标 → 转为 KTEX (modicon.tex) + modicon.xml → 推送同步
```

---

## 二、实战复盘：为什么必须“以本地源码为准”？

### 1. 环境核对结论（WeGame 饥荒单机版）
打开游戏根目录（本机为 `C:\WeGameApps\rail_apps\饥荒：单机版(2000013)`）作为 AI 工作区后，通过检查本地文件确认：
- **平台标识**：`data/scripts/mods.lua` 首行 `local RAIL = true`（WeGame Rail 平台）。
- **Mod API 版本**：`MOD_API_VERSION = 6`（见 `data/scripts/mods.lua`）。
- **DLC 目录结构**：
  - `data/scripts/` — 本体（Base）
  - `data/DLC0001/scripts/` — 巨人国（Reign of Giants）
  - `data/DLC0002/scripts/` — 海难（Shipwrecked）
  - `data/DLC0003/scripts/` — 哈姆雷特（Hamlet）
- **`modinfo.lua` 兼容性字段**（见 `data/scripts/modindex.lua`）：必须显式声明 4 个单机开关，否则会触发加载警告：
  ```lua
  api_version = 6
  dont_starve_compatible = true
  reign_of_giants_compatible = true
  shipwrecked_compatible = true
  hamlet_compatible = true
  ```

### 2. 网传教程 vs 本地源码的致命差异（最常见坑！）

本次调研阶段发现，网络搜索到的大量教程把 **联机版（DST）** 和 **单机版（DS）** 混为一谈。如果直接照搬，Mod 必然报错或失效：

| 踩坑点 | 网传教程（联机版 DST 写法，单机版会炸！） | 本地单机版正确写法 |
| :--- | :--- | :--- |
| API 版本 | `api_version = 10` | `api_version = 6` |
| 世界/主机判断 | `if not TheWorld.ismastersim then return end` | 单机版没有 `TheWorld`，直接用 `GLOBAL.GetWorld()` / `GLOBAL.GetPlayer()`，无需判断 `ismastersim` |
| 树桩机制误解 | 误以为树倒后会生成 `evergreen_stump` 新 Prefab | 单机版不会生成新 Prefab，而是原地给原实体打 `"stump"` 标签、切换动画，并重建 `workable` 为 `ACTIONS.DIG` |
| 掉落物硬编码 | 误以为所有树桩挖掉都掉 `log` | 实际活木树/桦树精/茶树精掉 `livinglog`，利爪棕榈掉 `cork`，块茎树掉 `tuber_crop`，且哈姆雷特树桩带 `mystery` 宝藏 |

### 3. 全 DLC 15 类树木源码排查发现的隐蔽边界

通过扫描本体 + 3 个 DLC 的全部 `prefabs/*.lua`，发现了 6 个仅靠常识几乎必踩的隐蔽坑：

1. **蘑菇树（`mushtree.lua`）**：砍倒变树桩的逻辑不在 `onfinish`，而写在 `onwork`（`workleft <= 0`）里，且实体没有 `"tree"` 标签。
2. **洞穴香蕉树（`cave_banana_tree.lua`）**：变树桩后**不加 `"stump"` 标签**，而是设置 `inst.stump = true`；挖掘回调写在 `onwork` 里，而 `onfinish` 仍残留旧的 `chopped`。
3. **海难红树林（`mangrove.lua`）**：水生树木砍倒后变成的树桩没有 `ACTIONS.DIG`，依靠 `growable` 自动再生；**绝不能删除**，否则红树林永久绝种。
4. **烧焦树（`burnt`）**：砍倒后移除 `workable` 直接烧碎掉木炭，不形成可挖掘树桩，必须排除避免误多掉木头。
5. **飓风吹倒（`blowinwindgust`）**：海难与哈姆雷特中飓风通过 `OnGustFall` 直接调用 `chop_down_tree`，绕过了 `Workable:WorkedBy`。
6. **哈姆雷特块茎树（`tubertrees.lua`）**：平时用砍刀（`hackable`）而非斧头（`workable`）；处理时必须用严格白名单，防止误伤竹子、藤蔓等砍完后需要铲子挖根移植的植物。

### 4. 本次采用的“零硬编码 + 十大防 Bug”核心方案

最终我们在 [modmain.lua](../modmain.lua) 中设计了更优雅、对第三方 Mod 树木也通用的方案：
- **组件原型 Hook**：通过 `AddComponentPostInit("workable", ...)` 获取类元表 `getmetatable(self)`，仅对 `Workable:WorkedBy` 包装一次（零额外闭包开销）。
- **状态跃迁判定**：仅在“工作前为 `ACTIONS.CHOP` 且非树桩”→“工作后变为有 `stump` 标签（或 `inst.stump == true`）且 `workable:GetWorkAction() == ACTIONS.DIG`”时触发，天然排除烧焦树、海难红树林和世界原本已有的树桩。
- **复用原版挖掘回调 + 保留倒下动画**：
  - 立即移除 `workable` / `burnable` / `propagator` / `inspectable` / 物理碰撞 / 小地图图标，加 `NOCLICK` 标签并设 `inst.persists = false`（防止倒下动画期间被二次挖掘、点燃或保存退出残留幽灵树桩）。
  - 执行原版挖掘回调（同时兼容 `onwork` 与 `onfinish`）前，临时屏蔽 `inst.Remove`（并用 `pcall` 保护确保还原），让木头/活木/软木/块茎/寻宝奖励瞬间弹出，同时保留实体播放完整的倒下动画与震屏。
  - 通过 `animover` + `entitysleep` + `1.8s` 定时器三重兜底清理实体。
- **不误伤特殊角色机制**：直接调用原版挖掘回调而非再次触发 `WorkedBy(ACTIONS.DIG)`，避免哈姆雷特植物人（Wormwood）因自动挖树桩被双倍扣除理智。

---

## 三、Mod 图标制作与 KTEX (`.tex`) 转换实战经验

饥荒 Mod 的图标在 `modinfo.lua` 中通过以下两个字段声明：
```lua
icon_atlas = "modicon.xml"
icon = "modicon.tex"
```

### 1. 图标美术与尺寸建议
- **风格**：饥荒哥特手绘墨水风格（粗手绘黑线、复古羊皮纸/暗森林色调、带手绘边框、**画面无文字**）。
- **推荐尺寸**：`128x128`（2 的幂次方，带完整 8 级 Mipmap：`128, 64, 32, 16, 8, 4, 2, 1`）。

### 2. 本地实证的 KTEX 格式规范（免第三方工具，原生无损！）
通过直接解析本地已安装 Mod（如 `DisplayFoodValues.tex`）的二进制头部并反向解码验证，确认了单机版原生支持的 **无压缩 RGBA8888 KTEX** 规范：
- **Magic**：4 字节 ASCII `"KTEX"`
- **Spec（32-bit 小端无符号整数）**：
  - `platform = 0`（bit 0..3）
  - `pixel_format = 4`（RGBA8888，bit 4..8）
  - `texture_type = 1`（2D，bit 9..12）
  - `num_mips = 8`（128x128 完整 8 级，bit 13..17）
  - `flags = 0`（bit 18..19）
  - `fill = 0xFFF`（bit 20..31）
- **Mipmap 头（每级 10 字节，共 80 字节）**：`<uint16 width><uint16 height><uint16 pitch=0><uint32 data_size=w*h*4>`
- **像素数据（核心防坑！）**：
  - 字节序为 **`R, G, B, A`**
  - 行序为 **OpenGL 坐标系（底部向上）**，即写入像素时**必须从 `y = height - 1` 遍历到 `0`（垂直翻转）**，否则游戏内图标会上下颠倒！
- **验证方法**：总大小对于 128x128 完整 Mipmap 恒为 `8 + 80 + (128² + 64² + 32² + 16² + 8² + 4² + 2² + 1²) * 4 = 87,468` 字节，且务必反向解码为 PNG 肉眼确认方向和色彩。

### 3. `modicon.xml` 标准模板
```xml
<Atlas>
    <Texture filename="modicon.tex" />
    <Elements>
        <Element name="modicon.tex" u1="0" u2="1" v1="0" v2="1" />
    </Elements>
</Atlas>
```

### 4. Windows 一键将 PNG/JPG 转为 `modicon.tex` 的 PowerShell 脚本
无需安装 Python Pillow 或外部软件，直接利用 Windows 自带的 `.NET System.Drawing` 即可运行：

```powershell
# 用法：将 $srcPath 改为你的源图路径，$texPath 改为输出的 modicon.tex 路径
Add-Type -AssemblyName System.Drawing

$srcPath = "path\to\icon.png"
$texPath = "path\to\modicon.tex"
$srcImg = [System.Drawing.Image]::FromFile($srcPath)

function Resize-Bitmap($img, [int]$size) {
    $bmp = New-Object System.Drawing.Bitmap($size, $size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
    $g.DrawImage($img, 0, 0, $size, $size)
    $g.Dispose()
    return $bmp
}

$sizes = @(128, 64, 32, 16, 8, 4, 2, 1)
[uint32]$spec = [uint32]0 -bor ([uint32]4 -shl 4) -bor ([uint32]1 -shl 9) -bor ([uint32]$sizes.Count -shl 13) -bor ([uint32]0xFFF -shl 20)

$ms = New-Object System.IO.MemoryStream
$bw = New-Object System.IO.BinaryWriter($ms)
$bw.Write([System.Text.Encoding]::ASCII.GetBytes("KTEX"))
$bw.Write([uint32]$spec)

foreach ($s in $sizes) {
    $bw.Write([uint16]$s); $bw.Write([uint16]$s); $bw.Write([uint16]0); $bw.Write([uint32]($s * $s * 4))
}
foreach ($s in $sizes) {
    $bmp = Resize-Bitmap $srcImg $s
    $buf = New-Object byte[] ($s * $s * 4)
    $pos = 0
    for ($y = $s - 1; $y -ge 0; $y--) {
        for ($x = 0; $x -lt $s; $x++) {
            $c = $bmp.GetPixel($x, $y)
            $buf[$pos] = $c.R; $buf[$pos+1] = $c.G; $buf[$pos+2] = $c.B; $buf[$pos+3] = $c.A
            $pos += 4
        }
    }
    $bw.Write($buf)
    $bmp.Dispose()
}
$bw.Flush()
[System.IO.File]::WriteAllBytes($texPath, $ms.ToArray())
$bw.Dispose(); $ms.Dispose(); $srcImg.Dispose()
```

> **编码注意**：PowerShell 中做位运算构造 `spec` 时，必须把每个字面量显式强转为 `[uint32]`，否则 `0xFFF -shl 20` 会按有符号 `int32` 溢出为负数。

---

## 四、给未来自己的「AI 制作饥荒 Mod 提示词模板」

下次想做新 Mod 时，在 WeGame 饥荒单机版游戏目录打开 AI，直接复制以下提示词并替换【需求】：

```markdown
当前工作区是我的 WeGame《饥荒：单机版》游戏目录（包含本体、DLC0001 巨人国、DLC0002 海难、DLC0003 哈姆雷特，Mod API Version = 6）。
请先参考 `mods/no_tree_stumps/docs/ai-modding-guide.md` 了解我的游戏环境与避坑规范。

我现在想制作一个新 Mod：【在这里清晰描述你的 Mod 需求】。

请严格按以下步骤进行：
1. **源码调研**：直接搜索并阅读本地 `data/` 及全部 3 个 DLC 中相关的 prefabs / components 源码，列出所有涉及的实体、差异点与边界情况（严禁混用联机版 DST API，如 api_version=10、TheWorld.ismastersim）。
2. **方案规划**：给我一份详尽的实现方案与防 Bug 清单，包含建议的 `configuration_options` 配置项，经我确认后再写代码。
3. **版本同步**：先在 `mods/<mod_folder>/` 初始化 Git 并通过已登录的 `gh` CLI 创建 GitHub 仓库关联同步。
4. **编码与静态校验**：编写 UTF-8 无 BOM 的 `modinfo.lua`、`modmain.lua`、`README.md`，校验语法块闭合且无 DST API 残留。
5. **图标制作**：生成饥荒手绘风格无文字图标，按 KTEX (RGBA8888 + OpenGL 垂直翻转 + 8 级 Mipmap) 规范转为 `modicon.tex` 与 `modicon.xml` 并反向解码校验方向与颜色后配置到 `modinfo.lua`。
6. **提交推送**：提交并推送到 GitHub，给出游戏内实测清单。
```

---

## 五、常用开发调试小贴士

- **快速免勾选调试**：开发时可在游戏目录 `mods/modsettings.lua` 中取消注释 `ForceEnableMod("你的Mod文件夹名")` 和 `EnableModDebugPrint()`，调试完毕记得注释回去。
- **游戏日志位置**：如果 Mod 加载报错或游戏崩溃，可查看 `Documents\Klei\DoNotStarve\log.txt` 获取完整 Lua 堆栈。
- **常用全局钩子（见 `data/scripts/modutil.lua`）**：
  - `AddPrefabPostInit(prefab, fn)` / `AddPrefabPostInitAny(fn)`
  - `AddComponentPostInit(component, fn)`（修改组件类原型性能最好、兼容第三方 Mod）
  - `AddPlayerPostInit(fn)`
  - `AddSimPostInit(fn)`
  - `GetModConfigData(optionname)`（读取 `modinfo.lua` 中的配置值）
- **编码规范**：所有 `.lua` 与 `.xml` 文件统一保存为 **UTF-8（无 BOM）**，中文可直接在 WeGame / 汉化版单机饥荒中正常显示。
