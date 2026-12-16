# Windows 版对齐移植方案与早期决策

> 本文记录 2026 年 8–10 月对照 Snap.Hutao 与 Remastered 时的设计依据。下文的「现状」、体积和实施顺序均指当时的版本。当前范围见 [README](README.md)，模块位置见[工程地图](docs/ARCHITECTURE.md)，开发顺序以[移植清单](docs/PORT_TODO.md)为准。
>
> 维护导航、首页、壁纸或图标时，可参考原来的信息层级。当前版本支持离线背包和公开的游戏启动入口。胡桃云服务、注入和进程控制仍在范围外。图片随包与按需下载的分工见[下载目录](docs/DOWNLOAD_LIBRARY.md)。

---

## 一、侧边导航对齐（Index.ets sideNav）

Windows 版 MainView.xaml 真实分组（中文文案取自 SH.resx）：

| 组 | 导航项 | 图标(Resource/Navigation) | 鸿蒙现状 | 动作 |
|---|---|---|---|---|
| 置顶（无组头） | 主页 | **Announcement.png（彩色 PNG）** | 用了 LaunchGame 图标 | **换 nav_Announcement 图标**，保持普通样式（Windows 主页项与其他项同构，仅置顶） |
| 置顶 | 胡桃通行证/反馈中心/插件管理 | — | 无 | 不移植（云/注入） |
| 工具 | 启动游戏 | LaunchGame.png | 无 | 不移植（进程/注入链） |
| 工具 | 祈愿记录 | GachaLog.png | ✓ 工具组 | 保留 |
| 工具 | **成就管理** | Achievement.png | "成就"在数据组 | **移到工具组，改名"成就管理"** |
| 工具 | 实时便笺 | DailyNote.png | ✓ 工具组 | 保留 |
| 工具 | 我的角色 | AvatarProperty.png | ✓ 工具组 | 保留 |
| 工具 | 背包物品 | Backpack.png | 无 | 不移植（Yae 内存读取） |
| 工具 | 养成计划 | Cultivation.png | 数据组 | **移到工具组** |
| 周期 | 深境螺旋 | SpiralAbyss.png | ✓ | 保留 |
| 周期 | **幻想真境剧诗** | RoleCombat.png | "幻象真境剧诗"（错字） | **改名"幻想真境剧诗"**（页面标题同步） |
| 周期 | 幽境危战 | HardChallenge.png | ✓ | 保留 |
| 数据 | **角色资料** | WikiAvatar.png | 在"图鉴"组 | **移入数据组，页面改名"角色资料"** |
| 数据 | **武器资料** | WikiWeapon.png | 在"图鉴"组 | **移入数据组，页面改名"武器资料"** |
| 数据 | **怪物资料** | WikiMonster.png | 在"图鉴"组 | **移入数据组，页面改名"怪物资料"** |
| — | 每日签到/活动日历/游戏公告 | — | 在数据组 | **从导航移除，融合进主页**（页面保留，由主页卡进入）；我的页入口保留 |
| 底部 | 用户区（UserView 头像） | — | 设置/账号在组内 | 可选：账号项沉底模拟 PaneFooter |

目标结构（鸿蒙 sideNav）：
```
主页                    (nav_Announcement)
──工具──
祈愿记录 (GachaLog)     成就管理 (Achievement)     实时便笺 (DailyNote)
我的角色 (AvatarProperty)  养成计划 (Cultivation)
──周期──
深境螺旋  幻想真境剧诗  幽境危战
──数据──
角色资料 (WikiAvatar)   武器资料 (WikiWeapon)   怪物资料 (WikiMonster)
──系统──
账号与数据  设置
```

选中态对齐：Windows 为左侧强调色圆角指示条 + 轻微背景高亮 → 鸿蒙 navItem 增加 4px 左侧圆角指示条（app_primary）+ app_primary_bg。

## 二、主页（homeTabWide）融合签到/日历/公告

Windows 主页纵向流（AnnouncementPage.xaml）：
1. 问候卡（"旅行者，欢迎来到提瓦特大陆！" + 兑换码按钮——兑换码属云，跳过）
2. 胡桃公告 InfoBar（云，跳过）
3. **活动日历区**（左=卡池列表[版本徽章+40×40物品图标+倒计时+起止时间]，右=活动卡片网格[签到状态/双倍/历练/历战/剧诗/幽战模板]）
4. **仪表板卡片**（UniformPanel minWidth=300、卡高 204、Acrylic+阴影）：启动游戏(跳过)→祈愿记录→成就管理→实时便笺→日历→签到
5. **游戏公告 Pivot**（3 页签：活动公告/游戏公告/系统公告；卡片=1080:390 横幅图+副标题+标题+时间角标）

鸿蒙动作：
- homeTabWide 重排：欢迎横幅 → 活动日历区（已有 HomeActCard 网格，补卡池横幅列=HomeGachaCard 已有可复用）→ 卡片区（祈愿/成就[新 HomeAchievementCard：完成度环形]/便笺/签到）→ 公告区（HomeAnnouncementCard 扩成三分类页签）
- 签到/日历/公告完整页面保留（router 可达），仅从导航移除
- 新增 HomeAchievementCard（读 AchievementService 统计）

## 三、深浅色修复（137 处硬编码排查结论）

已有完整清单（详见会话记录）。实施：
1. **新增资源色**（base/dark）：
   | 资源 | base | dark |
   |---|---|---|
   | mask_scrim | #33F1F3F5 | #33111113 |
   | nav_scrim | #33000000 | #66000000 |
   | nav_border | #22000000 | #22FFFFFF |
   | text_tertiary | #3A3A3A | #C8C8CD |
   | text_hint | #B0B0B6 | #7A7A80 |
   | ambient_gradient_start/mid/end | #FFF3E8/#F7E8DC/#FFFFFF | #14110D/#2A2118/#1C1C1E |
2. **高优先修复 13 处**：DailyNoteCard 小组件 11 处（整卡浅色写死，换 $r 资源）+ EntryAbility 状态栏图标色（按 isDarkMode 分支 #FFFFFF/#1A1A1A，主题切换时重调）+ Index 底栏遮罩
3. **中优先 13 处**：sideNav 蒙层/边框、弹窗按钮 8 处（$r danger/text_secondary/app_primary）、DailyNote 氛围渐变
4. 低优先 23 处（元素色映射/二维码黑白色等）保持不动

## 四、背景图选项（SettingPage 外观区 + WallpaperLayer 重构）

Windows 五选项及可移植性（**下表为 2026-09 实际落地状态**）：
| 选项 | Windows 实现 | 结论 |
|---|---|---|
| 无背景图片 | 主题纯色底 | ✅ 已实现（none：主题纯色/渐变） |
| 本地随机图片 | 用户目录递归扫描 8 种格式，随机取 1（短期不重复），5 分钟轮换 | ✅ 已实现（DocumentViewPicker 选目录 + fs.listFile 递归 + Random） |
| 必应每日一图 | **胡桃云中转** api.snaphutaorp.org/wallpaper/bing | ❌ **已下线**（直连 cn.bing.com 图源不稳定）。旧偏好值 `bing` 在 `PreferencesStore.getBackgroundImageType()` 中迁移为 `none` |
| 胡桃每日一图 | 胡桃云 /wallpaper/today | ✅ **已实现**（`service/HutaoDailyImageService.ets`，原计划标"不移植"，后因 Bing 下线而启用） |
| 官方启动器壁纸 | 胡桃云 /wallpaper/hoyoplay（服务端选图） | ❌ 不移植（客户端无列表逻辑可复用） |

鸿蒙实现：`PreferencesStore` 存 `backgroundImageType('none'|'local'|'hutao')` + `backgroundImagePath`；`WallpaperLayer` 三态：none=主题底 / local=file:// 随机图 / hutao=每日一图（cacheDir 缓存）；设置页外观区提供三选项选择器 + 文件夹选择。拉伸 ImageFit.Cover（=UniformToFill）；遮罩用资源色 `wallpaper_mask`（浅 `#99FFFFFF` / 深 `#33000000`，注意 8 位 hex 为 `#AARRGGBB`）。

## 五、图片资源：替换 emoji 占位

**来源结论**：Windows 全部图标按 `https://api.snaphutaorp.org/static/raw/{Category}/{IconName}.png` 从胡桃云 CDN 取（Cloudflare，max-age=30 天），本地 SHA1 缓存。**米哈游官方源没有全品类按名取图规则**（仅角色侧脸 upload-bbs 可直取）。

**体量实测**：角色头像 118 张≈9MB；武器 246 张≈15MB；怪物 379 张≈19MB；技能+天赋≈6MB；材料 2640 张≈74MB；立绘/名片 300MB+。

**方案（推荐混合）**：
1. **打包进 rawfile**（用户已认可打包静态资源）：角色头像 + 武器 + 怪物 ≈ **43MB**（技能/材料量大，先运行时按需取）——写脚本从 CDN 批量下载到 `entry/src/main/resources/rawfile/icons/{AvatarIcon|EquipIcon|MonsterIcon}/`，NavIcon/Wiki 页 Image 优先 rawfile（`$rawfile('icons/AvatarIcon/UI_AvatarIcon_Ayaka.png')`），未打包类别回退 CDN+缓存。
2. 元数据 icon name 来源：现鸿蒙 Wiki 用 genshin.jmp.blue（slug 名），与 UI_AvatarIcon_* 名不一致 → 需引入 Snap.Metadata（gitcode/github 公开镜像）的角色/武器/怪物 JSON 提取 icon 字段（见第六节）。
3. 便笺/签到奖励、成就 Goal 图标（~100 张≈4MB）可一并打包（成就图标 UI_AchievementIcon_A001 系列）。

## 六、Wiki 三页功能对齐（阶段二大项）

Windows 结构：CommandBar(列表/网格切换+多条件搜索+加入养成计划) + SplitView 左列表右详情。
- 角色资料详情：简介(元素/武器类型/大头像/称号/生日/所属/命定座/四语CV)、养成材料、**属性基础数值曲线(等级滑条+突破+突破加成属性)**✅已实现、天赋三段+被动、命座 6、料理、语音表、故事 ✅全部已实现（立绘 FlipView/名片/攻略外链未做，属可选增强）
- 武器资料：抽卡头图、描述、属性曲线(90/70)、精炼 1-5（描述已回填 236/246 把）✅全部已实现、养成材料
- 怪物资料：描述、词缀、数值曲线(110 级滑条)✅已实现、**8 项抗性**、掉落物 ✅全部已实现
- 数据源：Snap.Metadata 仓库 JSON（Avatar/Avatar.json 散装、Weapon.json、Monster.json、Curve/Promote 曲线表）

鸿蒙动作：从 Snap.Metadata 公开仓库（github.com/SnapHutaoRemasteringProject/Snap.Metadata 或 gitcode 镜像）提取并精简打包：Avatar 精简字段(icon/name/quality/vision/weapon/birth/cv/skills/talents/cultivationItems)、Weapon 全量、Monster 全量(含 SubHurts 抗性/Drops) + 曲线表 → rawfile/metadata/*.json（估 5-15MB）。Wiki 三页改读本地元数据，UI 按 SplitView 结构重写，图片走第五节方案。

## 七、实施顺序

1. 深浅色修复（独立、收益立竿见影）→ 2. 导航重构+改名+主页融合（纯 Index.ets 为主）→ 3. 背景图选项（WallpaperLayer+设置）→ 4. 图标批量下载打包+替换 emoji → 5. Wiki 元数据+页面重写（工作量最大，最后做）

---

## 八、最终功能差异核对（2026-08-29 终审）

对照 Windows 1.20.0 全部导航功能逐项核验（排除项不变：胡桃云通行证/反馈中心/插件管理/背包物品注入/游戏进程注入链）：

| 功能 | 状态 |
|---|---|
| 主页（活动/卡池/仪表板/日历/签到/公告/入口） | ✅（宽屏：欢迎横幅 → 活动区[左池/右活动同框] → 仪表板 7 卡等高 204vp[启动游戏/祈愿/成就/便笺/旅行者札记/日历/签到] → 游戏公告；手机：单列堆叠 + 底部 HdsTabs） |
| 启动游戏（拉起本机 APP，不注入） | ✅ |
| 祈愿记录（总览统计 + SToken 重签刷新 + 头像流进度 + UIGF 导入导出） | ✅ |
| 成就管理（UIAF 互通） | ✅ |
| 实时便笺（含桌面卡片/通知） | ✅ |
| 我的角色（面板/圣遗物双爆分/命座） | ✅ |
| 养成计划 | ✅ |
| 深境螺旋 / 幻想真境剧诗 / 幽境危战 | ✅ |
| 角色资料 / 武器资料（精炼）/ 怪物资料（抗性/掉落/数值曲线） | ✅ |
| 账号多用户（登录/切换/删除，登录即选中） | ✅ |
| 设置（主题/背景/云资源同步/自动刷新/清空数据/无感验证接口） | ✅ |
| 风控全链路（1034/aigis/签到极验/统一浮层 + 自定义组合接口前置） | ✅ |

未实现的可选增强（数据/接口受限，已在文中标注）：角色立绘 FlipView 浏览、名片展示、米游社/B站攻略外链、
祈愿"历史记录列表"页签（用户选择保留总览精简形态）。

---

## 九、增量对齐（2026-09-06，对照 Remastered-latest 源码）

| 功能 | 鸿蒙实现 | 对齐点（Windows 源） |
|---|---|---|
| 应用图标 | AppScope/entry background(600²，完整 Windows 图标内切圆居中+浅底) + foreground(透明层) + startIcon(512² 原样) | `Assets/Square150x150Logo.scale-400.png` 原图，圆蒙版下栗色描边完整可见 |
| 千星奇域（颂愿）祈愿 | GachaType 1000/2000、`getBeyondGachaLog` 端点、size=5、op_gacha_type 解析、gacha_items.schedule_id 迁移、祈愿页"颂愿"模式切换 | `BeyondGachaLog` / `GachaLogTypedQueryOptions.BeyondSize=5` / `BeyondGachaLogItem.op_gacha_type` |
| UIGF v4.2 | 导出 hk4e + hk4e_ugc（op_gacha_type/schedule_id）；导入兼容 v4.2/v4.0/v3.x | `Service\UIGF` v4.2 `Hk4eUgcEntry/Hk4eUGCItem` |
| 极验自定义组合接口 | 设置→无感验证→设定验证请求接口；{0}=gt {1}=challenge 模板 GET，成功用返回的新 challenge 重放；触发风控时前置自动尝试 | `GeetestService.TryVerifyGtChallengeAsync` + `CustomGeetestClient` + `GeetestCustomCompositeUrl` |
| 前瞻直播兑换码 | 公告页"兑换码"入口：miyoushe home/new 定位直播（lives[0].live_url 或 navigator 直播兑换码/前瞻直播）→ act_id 提取 → miyolive refreshCode（x-rpc-act_id 头）→ code_list 弹层+复制 | `AnnouncementViewModel` 直播兑换码链路 + `MiyoliveClient.RefreshCodeAsync` |
| 五星明细归类 | 祈愿出金历史 item_type 改用服务端实际记录（常驻/颂愿池混有武器，不再按池名猜） | 对齐 Windows 角色/武器类型判定 |

---

## 十、基线推进（2026-10-24，对照 Remastered main `3b7475e` = 2.0.2.0）

- 参考源码仓已迁入工作区 `Snap.Hutao.Remastered-latest/`（git 独立、.gitignore 忽略；shallow 拉取 tags 1.20.2/v1.20.3/1.20.4/2.0.1 + main）。
- 数据仓已迁入工作区 `snap-hutao-data/`（git 独立、.gitignore 忽略）。
- 差距清单与实施批次（7A 祈愿期次历史+1.20.2/3 遗漏项、7B Wiki 皮肤立绘/G9、7C 账号洞察+AI 分析双通道+液态玻璃映射+评分算法）见 **[docs/GAP_2026-10-24.md](docs/GAP_2026-10-24.md)**。
- compatibleSdkVersion 已升 26.0.0；API 26 运行时门控保留为防御性回退。
- 第一至九节保留早期基线的判断。后续逐项核对见 [Windows 源码核对表](docs/PORT_PARITY.md)。
