<p align="center">
  <img src="docs/icon.png" width="100" height="100" alt="VoidCore 紫色晶体与金色星环">
</p>

<h1 align="center">VoidCore · 虚空核心</h1>

<p align="center">
  在冒险指南里收藏装备，决定这枚虚空核心该用哪个拾取专精。
</p>

<p align="center">
  <a href="https://github.com/KyleYueye/VoidCore/releases/latest"><strong>下载最新版</strong></a> ·
  <a href="CHANGELOG.md">更新记录</a> ·
  <a href="https://github.com/KyleYueye/VoidCore/issues">反馈问题</a> ·
  <a href="LICENSE">MIT</a>
</p>

VoidCore 是一款面向《魔兽世界》正式服的中文插件。它把赛季地下城、团本首领、装备收藏和虚空核心（Roll 币）拾取记录放在冒险指南旁边。每次准备掷骰时，都可以比较当前角色各个拾取专精的剩余掉落池。

## 安装

1. 从 [Releases](https://github.com/KyleYueye/VoidCore/releases/latest) 的 **Assets** 下载 `VoidCore-版本号.zip`。GitHub 自动生成的 Source code 压缩包供开发者使用。
2. 退出游戏，把压缩包里的 **VoidCore** 文件夹解压到 `World of Warcraft/_retail_/Interface/AddOns/`。
3. 确认路径是 `AddOns/VoidCore/VoidCore.toc`，重启游戏并在插件列表启用 **虚空核心**。

**从 VoidcoreAdvisor 切换时**，先停用旧主插件和生成工具，避免两个面板或命令同时响应。VoidCore 独立保存数据，首次使用不会导入旧版收藏和记录。已经使用本项目同名本地版的玩家可以沿用现有 VoidCore 存档。

## 用一枚 Roll 币之前

1. 按 `Shift + J` 打开冒险指南，进入当季地下城或团本首领页面。右上角的紫色晶体可以收起或展开面板。
2. 点击装备旁的**金色五角星**收藏目标。同一槽位可以收藏多件。回到总览，就能按副本或首领查看收藏进度和已获取件数。
3. 比较右侧各专精的命中率。没有收藏时，`0/10` 表示这个专精还有 10 件可掉落装备，当前没有目标。
4. 使用虚空核心后，输入 `/vca rolls` 查看记录。需要补记时，点击装备旁的**背包图标**，手动记录会保留当时可读取的物品等级。

在游戏选项的 **插件 → 虚空核心** 中，可以调整拾取专精提醒，并按需开启额外掷骰确认窗口。

## 命中率怎么算

**预计命中率 = 该专精尚未获取的收藏件数 ÷ 该专精剩余可掉落件数**

| 同一个拾取专精 | 未获取的收藏 | 剩余掉落 | 预计命中率 |
| --- | ---: | ---: | ---: |
| 起初有 5 件可掉落，收藏了其中 2 件 | 2 | 5 | 40% |
| 拿到 1 件未收藏装备 | 2 | 4 | 50% |
| 再拿到 1 件收藏装备 | 1 | 3 | 33% |
| 拿齐收藏 | 0 | 2 | 0% |

同一来源和难度下，换专精不会让已获取的装备重新参与计算。团本普通、英雄、史诗难度分开记录获取状态。大秘境按 10 层以下和 10 层及以上分开统计，未检测到当前层数时默认展示高档位。

计算假设剩余物品等概率掉落，结果取决于冒险指南提供的物品和已获取标记。游戏实际掉落可能受额外规则影响。

## 赛季与记录

- **自动更新**　首次加载、客户端版本或赛季轮换发生变化时，插件会核对副本与掉落。平时使用本地缓存。
- **新赛季缺少副本**　点击“更新赛季副本”，或输入 `/vca refresh`。离开副本、脱离战斗并关掉冒险指南，等读取完成后再打开。世界首领页面不会加入团本列表。
- **套装兑换物**　保留当前团本的职业套装兑换物。对新物品，还会尝试从物品说明识别套装用途。玩具、炉石和家园装饰品会被过滤。
- **查找拾取**　用滚轮浏览，按角色、近 7 天、来源、手动标记或收藏命中筛选。可搜索装备、角色、首领或物品 ID。
- **纠正记录**　点击记录右侧的叉并确认，只删除该条历史。要改动命中率，请在装备列表中单独更正背包标记。

## 常用命令

`/voidcore` 和 `/vca` 通用。

| 命令 | 用途 |
| --- | --- |
| `/vca rolls` | 打开拾取记录 |
| `/vca rolls 270910` | 用关键词或物品 ID 检索记录 |
| `/vca season` | 查看赛季、已识别副本和掉落数量 |
| `/vca refresh` | 重新读取赛季副本和掉落 |
| `/vca addraid` | 尝试补充当前冒险指南打开的团本 |
| `/vca version` | 查看插件版本 |

## 兼容与反馈

本版以正式服 12.1.7 为主要目标，清单也声明了 12.1.5 和 12.2.0 测试客户端的接口版本。测试服的冒险指南数据可能不完整。遇到缺失掉落时，请在 [Issues](https://github.com/KyleYueye/VoidCore/issues) 附上游戏版本、插件版本、职业、专精、副本或首领、难度及物品 ID。截图请遮挡角色和账号信息。

## 致谢与许可

本项目基于 rolferik12 的 [Voidcore Advisor 2.4.0](https://www.curseforge.com/wow/addons/voidcoreadvisor) 独立维护，保留[上游 MIT 许可](https://www.curseforge.com/wow/addons/voidcoreadvisor/license)。VoidCore 的改动同样采用 [MIT 许可](LICENSE)。

