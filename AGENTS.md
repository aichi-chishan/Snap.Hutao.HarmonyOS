# Snap.Hutao.HarmonyOS 开发约定

这是一个个人维护的 ArkTS / ArkUI 项目。先读 [README](README.md) 了解用户流程，再从[当前待办](docs/PORT_TODO.md)找具体差距。[工程地图](docs/ARCHITECTURE.md)列出了页面和数据的归属。

## 一次改动怎么做

1. 先看 `git status -sb`，确认已有修改和当前分支。日常在 `dev` 开发，`main` 保存验证过的稳定版本。不要重置、暂存或覆盖别人的工作。切分支会影响已有修改时先停下核对。
2. 只处理一个能独立验证的行为。对照 [Windows Remastered](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered) 的视图、命令和数据服务，记录参考提交与落差。工作区若有独立仓 `Snap.Hutao.Remastered-latest/`，优先只读查阅。当前参考提交为 `ae39e13cf`，旧日期文档仅供追溯。
3. 让代码、回归和对应文档一起提交。修小问题可改现有章节。用户操作变化更新 README 或使用说明，数据格式变化更新[数据与交换](docs/DATA_AND_INTERCHANGE.md)，验证步骤进[测试说明](docs/TESTING.md)或模块文档。只在确有新主题时另建文档。
4. 只暂存确认过的路径，运行 `git diff --cached --check`、`git diff --cached --stat` 和 `bash ci/check-privacy.sh`，再人工看一遍差异。提交标题讲清模块和效果，例如 `fix(calendar): keep the selected date on retry`。
5. 推送 `dev` 后核对同一提交的 GitHub CI。成功后再更新待办状态。记录未实测的设备场景。小改动可直接提交，不要求 PR、审批人或额外分支。只有维护者要求同步稳定版时才将已验证的提交快进到 `main`。发布和版本变更另行决定。

## 边界

- 当前发布版本 **2.0.1.0**，与 Windows `2.0.1` 包清单一致。更新参考仓或元数据不改版本号。API 26 起，最低和目标 SDK 皆为 `26.0.0`，支持 phone / tablet / 2in1。保留 API 26 材质与动效的防御性回退。
- 米哈游接口限国服。优先简体中文和英文，保留已有语言和原始档案。禁止实现胡桃云账号服务、注入、插件、进程内读取、注册表切号或游戏进程链。通行证和云统计入口保持纯说明，不联网、不读写凭据。公共图标和每日壁纸静态源保留。
- **全部编译只用 GitHub CI**，包括主机测试中的 ArkTS 转译、原生检查及 HAP 构建。不要在开发机执行 Hvigor、DevEco 构建或本地测试编译。CI 模板是 [ci/build-profile.ci.json5](ci/build-profile.ci.json5)。需要时从同一次成功运行取包和构建报告。核验、签名、真机操作与编译分开。
- 本地鸿蒙技能在 `.agents/skills/`。改 ArkTS、UI 或多端适配前先读匹配的技能与参考。仅用 `.agents/` 管理配置，MCP 在 `.agents/mcp.json`。不创建或使用 `.zcode/`，不改技能备份。确需更新时通过 DevEco CLI 刷新真实文件副本，不使用链接。

## 写代码时

- 遵循 `pages → viewmodel → service → data(repo/network) → model`。页面处理交互和渲染，视图模型持有页面状态，服务负责请求与计算，仓库负责 SQL 和事务。避免在渲染中反复建索引、排序或读取文件。长列表使用稳定业务标识，按需获取可见条目。
- ArkTS 严格类型，声明变量和回调参数类型，使用具体类或接口约束对象字面量，避免 `any`。V1 可观察数组用整体替换。动态内容不要依赖多参数 `@Builder` 刷新，改为渲染时读取状态或单一按引用参数。复用项的键必须覆盖会影响展示的变更。桌面卡片保留 `@ComponentV2` 和与推送键一致的 `@Local`。
- 账号、UID、区域、档案、项目、语言或数据库归属变化时丢弃过期结果。页面隐藏或销毁时取消不再需要的监听和刷新。空 UID 禁止创建祈愿归档。导入、恢复和跨窗口写入需要核对归属，保存前确认预览仍有效。
- 修改登录和风控前阅读 `data/network/`。保留统一的 `RiskVerifier`、`RiskVerifyService` 和 `RiskVerifyModal` 处理路径，尊重验证失败、取消和重放边界。禁止绕过验证或在页面复制协议。
- 可见文案使用资源，新增字符串先查现有名称。游戏译名仅用于显示，保留原始 ID、数值和导出字段。富文本只解析支持的格式，其余用 `WikiMetaService.cleanText()` 安全降级。

## 界面习惯

- 导航、首页、壁纸和图标先看 [PORTING_PLAN.md](PORTING_PLAN.md)。新增路由登记在 `resources/base/profile/main_pages.json`，核对 `Index.ets` 侧栏、窄屏入口、宽屏内嵌和返回。宽屏嵌入保留 `embedMode`。
- 用组件自身宽度和 `onAreaChange` 做布局。窗口达到 720 vp 显示侧栏，内嵌内容达到 840 vp 才分栏，1200 vp 以上首页可用四列。小窗优先可读与可操作。可点击行、按钮、卡片支持鼠标悬停。装饰图标不能抢走外层点击。
- 按钮、卡片、浮层、导航用 [UiSurface](entry/src/main/ets/common/UiSurface.ets) 的修饰器和槽位。保留普通、高级材质与系统等级联动，不直接拼写 systemMaterial 或新增纯色卡片。内滚动用原生渐隐，动效使用 [Motion](entry/src/main/ets/common/Motion.ets)，尊重减少动效设置。导航切换通过 `Index.switchTo`。
- 颜色使用 `$r('app.color.…')` 和 base/dark 成对资源，元素和品质色映射除外。八位色顺序为 `#AARRGGBB`。避免大面积渐变。窗口全屏布局完成后设不透明主题底色，壁纸交给 `WallpaperLayer`。浅色、深色、跟随系统需即时切换。
- 展示已有数据时保持安静。只显示对操作有帮助的时间和状态。网络失败后允许继续查看归属有效的本地内容，不能把失败当作有效空结果。切换账号、恢复和删除后重新校验。
- [桌面卡片](docs/DESKTOP_WIDGETS.md)从 FormKit 取得尺寸，只使用卡片支持的 ArkUI 能力和已打包的素材。便笺只向对应的扩展和卡片名称发送记录。装饰卡独立管理，不读取账号。应用内控件的悬停与区域变化规则不直接套到桌面卡片。
- 图标通过 `MetaIcon`，名片大图通过 `NameCardImage`。GitHub CI 在独立暂存目录生成预览和索引，角色立绘按需获取。不要删除原始图标，缺图保留可理解的占位。数据仓 `snap-hutao-data/` 独立维护，更新方式见[维护说明](docs/HANDOFF.md#更新游戏数据)。

## 隐私和设备

- 不读取或提交本地签名密钥、账号凭据、真实数据库、导出备份、用户截图、控件树或原始日志。设备临时资料放在被忽略的 `.local/` 或 `.debug/`，测试用合成数据。根目录 `build-profile.json5`、`local.properties`、`example/` 与独立仓不入库。不要改动 Windows 已安装软件及其用户数据。
- 设备连接且获授权时才调试。先核对设备、包名、签名与版本。优先同签名覆盖并保留数据，签名不匹配时停下核对，不能自动卸载、清库或重置。未连接时只记录代码与 CI 证据。
- 不批量删除源码、资源或不明文件，不改系统配置，不强推，不自动发布。清理仅限能确认归属的临时产物。删除分支、破坏性操作和外部发布需有明确授权。
