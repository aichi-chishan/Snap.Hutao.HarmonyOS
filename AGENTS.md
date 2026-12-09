# AGENTS.md — Snap.Hutao.HarmonyOS

这是把 Windows 版胡桃启动器（Snap.Hutao）移植到鸿蒙（HarmonyOS/ArkTS）的项目。开发前请先读本文件，避免踩坑。

## 项目定位
- 移植 Windows 版胡桃工具箱到鸿蒙，PC/Pad 力求还原，手机优化布局。对齐上游为社区重制版 **Snap.Hutao.Remastered**（SnapHutaoRemasteringProject/Snap.Hutao.Remastered），参考源码仓在工作区 `Snap.Hutao.Remastered-latest/`（git 独立、.gitignore 忽略；基线 main `3b7475e` = 2.0.2.0，2026-10-23）。
- 当前对外发布版本固定为 **2.0.1.0**，与 Windows `2.0.1` 标签的包清单一致。更新上游参考源码时保持此版本，调整发布版本须由维护者指定。
- **这是 API 26 起的鸿蒙 APP**（compatibleSdkVersion = targetSdkVersion = 26.0.0，runtimeOS = HarmonyOS）。设备类型：phone / tablet / 2in1。
- **build-profile.json5 不入库**（含本地签名），API 版本改动只存在本地；换机后需手动把 compatibleSdkVersion/targetSdkVersion 设为 26.0.0（CI 侧同步 `ci/build-profile.ci.json5`）。
- 本机 SDK 仅 API 26（26.0.0.32 Beta2）；**唯一能装包的模拟器镜像需为 API 26**（待下载；现有 MateBook Pro 24 = API 24 已装不上 compatibleSdk 26 的包）。API 26 运行时门控（`Motion.detectImmersive` / `Index.panelMaterial` / `deviceInfo.apiAvailable`）在 compatible=26 后仅作**防御性回退**，勿删。
- **不移植**：所有胡桃云服务器功能（通行证/云备份/云统计/云攻略/云壁纸/反馈页）与注入类功能（背包内存读取/插件/游戏内悬浮/注册表切号/启动游戏进程链）。
  - 云功能**实现已删除**，只保留入口占位：导航「系统 → 胡桃通行证与云」与首页卡片指向 `pages/HutaoCloudPage.ets`（纯说明页，无网络请求、无凭据读写）；祈愿页「五星经验分布」同为占位说明（云统计已移除）。**勿在占位页里补实现**。
  - 静态资源 CDN（`StandardIconService` 图标、`HutaoDailyImageService` 每日壁纸）不属于云账号功能，保留。
- 仅国服（米哈游 API 用国服端点）。

## 关键环境与工具（务必利用）
- **鸿蒙开发 skill（46 个目录/50 个 SKILL.md）在工作区 `.agents/skills/`（真实文件副本，非软链）**：`hmos-arkui-develop-skill`、`hmos-arkts-syntax-checker`、`hmos-multidevice-*`、`hmos-arkui-mvvm-pattern`、`hmos-*crash-analysis` 等。改 UI/ArkTS/多设备适配前先查相关 skill。更新方式：`devecocli skills add --all --path "<工作区>/.agents/skills" -f`（禁止回退 junction/软链）。**工具配置一律走 `.agents/`，禁止使用/创建 `.zcode/`**。
- **DevEco CLI**：`devecocli`（npm `@deveco/deveco-cli`，自更新 `devecocli update`；当前 1.3.9）。常用：`devecocli build` / `devecocli check lint` / `devecocli emulator list|start|stop` / `devecocli skills list|add` / `devecocli docs update`（Git Bash 下若报 `tar: Cannot connect to C:`，前置 `PATH="/c/Windows/System32:$PATH"` 再跑）。
- **DevEco Code**：npm `@deveco/deveco-code`（bin `deveco`，当前 0.2.4），自带技能安装与 MCP 服务，更新走 `npm i -g @deveco/deveco-code@latest`。
- **MCP（配置在 `.agents/mcp.json`，顶层 `mcpServers`）**：`deveco-mcp`（`devecocli serve mcp`，ArkTS/C++ 静态语法检查；codegenie 无独立 CLI 入口，为 DevEco Studio 内部插件，不配置）。
- 编译：`hvigorw.bat assembleHap --mode module -p module=entry@default -p product=default --no-daemon`（DevEco Studio 自带，也可 `devecocli build`）。
- 主机回归：`npm ci --prefix ci --ignore-scripts` 后 `TYPESCRIPT_PATH=<工作区>/ci/node_modules/typescript node tests/run.cjs`。完整命令与验证范围见 [测试说明](docs/TESTING.md)。
- 模拟器：API 26 镜像待下载后 `devecocli emulator start "<镜像名>"`；hdc 在 SDK 的 `openharmony/toolchains/hdc.exe`（`E:\APP\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe`）。
- **hdc 注意（Git Bash）**：`file send` 源路径必须是**裸文件名**（cd 到 outputs 目录后 `hdc file send entry-default-signed.hap /data/local/tmp/entry.hap`），相对子路径会被追加成目录树；`bm install -p /data/...` 要加 `MSYS_NO_PATHCONV=1` 防止路径被转换。

## 目录结构
- `entry/src/main/ets/pages/`：页面（ArkTS @Entry/@Component），多数带 `@Prop embedMode`（宽屏内嵌去返回栏）。
- `entry/src/main/ets/service/`：业务逻辑（网络请求、元数据、计算）。命名 `XxxService`，多数单例。
- `entry/src/main/ets/viewmodel/`：页面状态容器（@Observed）。
- `entry/src/main/ets/model/`：数据模型 + `fromJson` 解析。
- `entry/src/main/ets/components/`：复用组件（`MetaIcon`/`PressCard`/`NavIcon`/`WallpaperLayer`/`Home*Card`）。
- `entry/src/main/ets/data/`：`db`（relationalStore SQLite 封装）、`network`（HoyolabClient/ApiClient/DsSigner/RiskVerifier）、`prefs`（PreferencesStore）、`remote`（ResourcePackService 云端资源包）、`repo`（CRUD）。
- `entry/src/main/ets/common/`：常量、日志、工具。
- `entry/src/main/ets/widgets/pages/`：ArkTS 桌面卡片（@ComponentV2，@Local 变量名与 Form 推送键一致，严禁回退 @Entry(storage) 写法）。
- `entry/src/main/resources/rawfile/metadata/`：本地元数据（从 Snap.Metadata 提取：avatar/weapon/monster/material + 曲线表）。
- `entry/src/main/resources/rawfile/icons/{Category}/`：打包图标（AvatarIcon/EquipIcon/MonsterIcon/Skill/Talent/ItemIcon 等，约 108MB）。
- `.agents/`：AI 工具配置目录（`skills/` 真实副本 + `mcp.json`；`skills.bak-*` 为历史备份，勿动）。已被 .gitignore 忽略。
- `Snap.Hutao.Remastered-latest/`：Windows 版参考源码仓（git 独立，shallow tag+main，基线 2.0.2）。差距分析见 `docs/GAP_2026-10-24.md`。
- `snap-hutao-data/`：独立数据仓库（素材/元数据 pipeline，git 独立）。两者均被 .gitignore 忽略。
- `example/`：Windows 版界面截图（参考 UI）。
- `PORTING_PLAN.md`：Windows 版对齐方案（导航/主页/背景图/图标/图鉴）；`docs/GAP_2026-10-24.md`：2.0.2 差距清单与实施批次。
- 当前工程地图、模块入口和接手步骤分别见 [架构](docs/ARCHITECTURE.md)、[数据与交换](docs/DATA_AND_INTERCHANGE.md) 和 [维护交接](docs/HANDOFF.md)。带日期的审计记录应对照当前实现使用。

## 架构与分层规则（重要）
- 严格分层：`pages → viewmodel → service → data(repo/network) → model`。页面不直接发网络请求、不直接拼 SQL；Service 不写 UI。
- 数据流向：`service` 拉取 → `repo` 落库 → `viewmodel` 聚合 → `pages` 渲染。
- 配色用资源色 `$r('app.color.xxx')`（base + dark 双色定义在 `resources/base|dark/element/color.json`）。**禁止用硬编码 hex 颜色字符串**（深浅色切换会失效、可读性差）——文字/背景/边框必须用 `$r`，元素色映射（七元素/品质色）例外。
- 背景：`WallpaperLayer` 支持 none（透传桌面+高级模糊）/local（本地随机）/bing。深色用 `isDarkMode`（AppStorage）实时切换。

## 编码约定
- ArkTS 严格模式：**禁用未类型化的对象字面量**（`{a:1}` 必须对应显式 class/interface）、禁用 `any`、`const`/`let` + 类型注解。
- 若为数组/Map/对象字面量，先声明 class 再 new；`@State` 数组整体赋值触发刷新。
- 颜色组件（文本/图标）注意换行符：部分文件是 **CRLF**，用 `\r\n` 精确匹配，或读后逐行处理。
- 新页面必须在 `resources/base/profile/main_pages.json` 注册 route，并在 `Index.ets` 的 `sideNav()`/`wideContent()` 接线。
- **多端断点规范**（onAreaChange 驱动，读**组件自身宽度**而非屏幕）：
  - 壳层（Index 侧边栏）：窗口宽 >=720 显示宽屏壳（`WIDE_VP`）；<720 手机底部 HdsTabs。
  - 页面/组件（内嵌页）：内容区宽 >=840 双栏宽屏（`isWide`）。
  - 超宽（>=1200 `isUltra`）：首页入口/活动网格扩为四列。
  - 三层阈值对象不同（窗口/内容区），720-840 之间出现"壳宽屏+内容单列"属预期（对齐 PC 窄窗口）。
  - **PC 鼠标悬停**：可点行/卡片/按钮一律加 `.hoverEffect(HoverEffect.Highlight)`（navItem/entryTile/PressCard/QTapButton/设置行已铺）。
- **动效统一走 `common/Motion.ets`**：spring 三档 / pageSwitch 非对称转场（宽屏内容切换经 `PageContainer`）/ riseIn 进场 / staggerDelay 错峰；导航选中指示条用 geometryTransition（切换必须经 Index.switchTo 的 animateTo 驱动）。应用级沉浸光感已开（module.json5 UIMaterial.state=enable）。
- **界面材质统一走 `common/UiSurface.ets`（勿绕过）**：模式（普通材质=磨砂半透明+发丝边+柔和阴影，非纯色 / 高级材质=沉浸光感 systemMaterial）与级别（跟随系统推荐/低/中/高）经 AppStorage（materialMode/materialLevel）全局发布，设置→外观→界面材质切换即时生效。四类槽位：导航壳层 SHELL_NAV / 悬浮页签 FLOATING_BAR（HdsTabs systemMaterialEffect）/ 全局浮层 OVERLAY_MODAL / 内容表面 CONTENT_SURFACE（卡片/中性按钮/弹窗，用 `CardSurfaceModifier`）。**禁止**手写 `systemMaterial(...)` 或新增纯色卡片背景；同类界面跨手机/平板/PC 用同一槽位。

## 已知坑（Do NOT trip）
- **整窗发黄（真因已定位：8 位色值顺序）**：
  1. **8 位 hex 是 `#AARRGGBB`，不是 CSS 的 `#RRGGBBAA`** —— 历史 bug：WallpaperLayer 遮罩写 `'#FFFFFF99'` 想表达"60% 白"，被解析为**不透明 `#FFFF99`（淡黄）** → 浅色模式整窗发黄（曾被误判为 linearGradient 问题）。深色那份 `'#00000033'` 同样被解析为**全透明**（A=00），遮罩完全失效。现已改为资源色 `wallpaper_base` / `wallpaper_mask`（base/dark 双定义，遮罩浅色 `#99FFFFFF`、深色 `#33000000`）。**新增半透明色一律用 `#AARRGGBB`**。
  2. 大面积背景仍**禁止 linearGradient**，基底一律纯色 `backgroundColor`（模拟器软渲染对渐变着色器支持不稳）。
  3. **颜色资源必须 `$r('app.color.x')`**——裸字符串 `('app.color.x')` 是无效色（透明/异常），曾让侧栏/按钮/桌面卡片全部失效（已全量修复，新代码勿再犯）。
  4. 窗口根背景必须**不透明主题色**（`setWindowBackgroundColor(透明)` 会让半透明像素叠上未初始化缓冲；且要在 `setWindowLayoutFullScreen` 就绪后调用，过早报 1300002）。窗口底色与 `wallpaper_base` 同色系：浅 `#FFF2F0EC` / 深 `#FF141418`。
- **@Builder 传参刷新规则（踩过：便笺卡数值不刷新）**：官方文档明确"**@Builder 按引用传递且仅传入一个参数时才触发动态渲染**"，传两个及以上参数时 @Builder 内部 UI 不随状态刷新。因此：
  - 会变的文案/图标/红点**不能作为 @Builder 参数**传入，要在渲染期用私有方法读组件状态（参考 `HomeDailyNoteCard.block(slot, wide)`、`HomeChallengeCard.slotCell(slot)`、`HomeSignInCard.awardCell(reward)`、`DailyNotePage.headerIconButton(slot)`）；
  - 参数只放**常量槽位**；`ForEach` 里用多参 @Builder 时，键值生成函数必须包含会变的字段（如 ``cd_${card.gachaType}_${card.totalCount}``），否则数据变了组件被复用、数值停留在首次渲染。
- **风控统一链路（勿绕过）**：1034/aigis/签到体内极验一律走 `RiskVerifyService`（Promise）+ 全局浮层 `RiskVerifyModal`（EntryAbility 挂 OverlayManager）；服务层重放用 `RiskVerifier.tryResolveRisk` / `RiskUiHelper.riskReplayHeaders`（game_record 只带 challenge；签到带 challenge+validate+seccode=validate|jordan）。极验结果键名是 `geetest_*`。页面旧的 GeetestVerifyPage 仅作兜底（RiskVerifyDialog 已删除，勿引用）。
- **空 UID 归档坑**：未登录时 `GachaRepo.getOrCreateArchive('')` 会建空归档覆盖默认 UID 逻辑。`HomeViewModel`/`GachaLogViewModel` 已在 uid 为空时跳过创建。改动相关逻辑必须守住这点。
- **主题三态**：跟随系统 = `EntryAbility.onConfigurationUpdate` 监听系统 → 写 `AppStorage.isDarkMode`；设置页 `applyTheme` 需同步 `themeMode` state。三态（浅/深/跟随系统）判定别写死。
- **`@Entry` + `@Prop embedMode`** 编译会有 WARN（非错误），可用。
- **图片资源**：优先 `MetaIcon`（$rawfile 离线）；rawfile 缺失时 `remoteFallback` 走 `ResourcePackService` 云端缓存。勿直接拼不存在的路径。
- **技能/怪物描述**含米哈游富文本 `<color=#>` / `{LINK#}`，用 `WikiMetaService.cleanText()` 清洗后再显示。

## 验证
- 改完 `hvigorw ... assembleHap` 编译通过（`BUILD SUCCESSFUL`）。
- 模拟机装机：`hdc shell bm uninstall -n com.example.snaphutaoharmonyos` → `hdc file send <hap> data/local/tmp/entry.hap` → `hdc shell bm install -p data/local/tmp/entry.hap` → 启动。
- 若报 `install sign info inconsistent`：先卸载旧包再装（旧版本签名不同，系统拒绝覆盖）。

## 命令执行安全原则（务必遵守）
- **执行命令要极其谨慎**：任何可能影响系统/删除/覆盖/关机/安装的命令，先确认其影响范围与证据，再执行。宁可让某些中间文件/原始文件留着占空间，也**不要**执行可能破坏电脑、破坏仓库、误删源码、关机重启之类的危险命令。
- 不主动 `rm -rf`、不批量删除源码或 `entry/src/main/resources` 下的资源；清理仅限明确自己创建的临时物（截图、临时脚本）。
- 不动 `build-profile.json5` 里的签名密钥/密码，不提交 `local.properties`（含本地路径）。
- `.agents/` 由工具链管理（skills 用 `devecocli skills add` 刷新、MCP 配置为 `.agents/mcp.json`），变更需明确说明缘由；**禁止创建/使用 `.zcode/`**。
- 关机、卸载系统组件、修改系统级配置等一律不做；如需用户决策，停下来问，而非擅自执行。
- 模拟器/设备命令（`devecocli emulator stop/shake`、`hdc shell bm uninstall` 等）仅在明确需要时使用，且只影响模拟器不伤宿主机。

## 素材管理（游戏版本更新时的同步流程）
- **已内置 rawfile 的图标类目**（`entry/src/main/resources/rawfile/icons/`）：AvatarIcon / EquipIcon / MonsterIcon / Skill / Talent / ItemIcon / NameCardIcon / NameCardPic / RelicIcon —— 全部打包进安装包，**无二次下载**（ResourcePackService 已从设置页退役，仅保留代码）。
- **角色立绘（GachaAvatarIcon）**：均幅 ~500KB/张（118 张 ≈58MB），当前**已随包内置**（`rawfile/icons/GachaAvatarIcon/`）。运行时优先走 `StandardIconService`（静态 CDN `raw/GachaAvatarIcon/UI_Gacha_AvatarIcon_{icon后缀}.png`）按需拉取 + cacheDir 沙盒缓存，rawfile 兜底；命名=角色 icon 去掉 `UI_AvatarIcon_` 前缀换 `UI_Gacha_AvatarIcon_` 前缀；旅行者无立绘（CDN 404 → 占位）。若需瘦身包体，在数据仓库跑 `python fetch-assets.py` 时**不**加 `--bundle-splash` 并移除该目录。
- **新增/更新素材**：在**独立数据仓库**（`snap-hutao-data/`，已迁入工作区内）运行 `python fetch-assets.py`（源：该仓库 `.local/upstream/Snap.Metadata/Genshin/CHS`，CDN：api.snaphutaorp.org/static/raw/{Category}/{Name}.png，8 并发、增量跳过）。脚本只写数据仓库的 metadata/ 与 icons/，不再写 APP 工程；同时回填 avatar_meta.json 的 nameCardIcon/nameCardPic 字段。
- **元数据更新**：同一脚本思路；重提 monster/weapon/avatar meta 后在数据仓库跑 `powershell -File gen-manifest.ps1` 重新生成清单（记得改 channelVersion），推送 aichi-chishan/snap-hutao-data 仓库；APP 设置→游戏数据更新→立即更新即可热更（元数据远端优先、rawfile 兜底，图标 MetaIcon 自动优先远端）。
- MetaIcon 引用约定：`category` = icons 下目录名，`name` = 文件名（去 .png）。名片大图背景直接 `Image($rawfile('icons/NameCardPic/{name}.png'))`（全幅场景不走 MetaIcon）。

## 变更敏感区
- 改导航（Index.ets）/首页卡片/背景/图标资源前，先看 `PORTING_PLAN.md` 了解 Windows 对齐目标。
- 改登录/风控（RiskVerifier/Geetest）前，先读 `data/network/` 下相关文件，别破坏 1034 重放链。
