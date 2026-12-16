# Snap.Hutao.HarmonyOS

胡桃工具箱的 HarmonyOS 移植版。当前发布版本为 **2.0.1.0**，与 [Windows 版 2.0.1 的包清单](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/7a9df50ea688ad9ae9740ff286e0457ee3cb27af/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Package.appxmanifest) 一致。项目使用 ArkTS 和 ArkUI，支持 API 26 起的手机、平板和二合一设备。平板和宽窗口采用侧栏、工具栏与列表详情分栏，手机使用底部页签。

[下载发布包](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/releases) · [开发分支](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/tree/dev) · [路线图](ROADMAP.md) · [移植清单](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/dev/docs/PORT_TODO.md) · [文档](docs/README.md)

## 下载和安装

从 [GitHub Releases](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/releases) 下载文件名以 `-unsigned.hap` 结尾的附件，核对发布说明中的 SHA-256。包名为 `com.example.snaphutaoharmonyos`。安装者使用自己的调试证书、密钥库以及与包名、证书和目标设备匹配的调试 Profile，通过 `hap-sign-tool sign-app` 签名，再用 `hdc install` 安装生成的已签名 HAP。覆盖安装时应沿用原签名。[华为命令行签名指南](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/ide-hmos-command-line-building-app/)

## 初次设置

新安装首次打开时，首页提供可跳过的设置卡片。选择语言和界面材质、按需下载离线原图、从 Windows 版导入自己保存的数据库副本，三步都可跳过。打开应用不需要等待图片下载。在首次设置的导入预览中调整窗口宽度，可以继续核对已选档案。离开首页或切换账号会关闭预览。已使用过的安装升级后仍可通过设置调整这些选项。

## 功能

下表描述当前源码。公开发布包和开发分支可能同为 `2.0.1.0`。GitHub CI 构建带有提交号，可在设置中检查应用更新后打开“提交与文件变更”，核对当前构建与所选发布标签之间的差异。

| 入口 | 可以做什么 |
| --- | --- |
| 主页 | 查看祈愿保底、成就、便笺、札记、材料周历、签到和公告。点击活动首个奖励可查看完整清单，关闭首页日历会停用该区的请求和计时 |
| 祈愿、成就、背包 | 按本地档案浏览、筛选和统计。祈愿支持增量与全量刷新、期次记录、常规祈愿和颂愿。背包装备卡显示穿戴角色、主副词条、强化次数和套装，超宽窗口可并排对比。通过 UIGF、UIAF、UIIF 交换各自的数据 |
| 我的角色、养成计划 | 查看角色属性、装备、天赋、命座解锁状态、特殊效果和圣遗物评分，按角色或武器筛选养成候选，可连同已装备的武器一起规划。按突破与天赋计算材料，根据项目时区优先显示今天能刷的目标 |
| 周期挑战 | 按期查看深境螺旋、幻想真境剧诗和幽境危战的阵容、战斗与统计，未登录时可选择「查看已导入战绩」只读浏览 Windows 迁移的记录 |
| 角色、武器、怪物资料 | 离线查找本地游戏资料，比较等级和突破数值、查看天赋、命座、特色料理和绘想游迹，展开语音与故事、区分同名掉落物的星级，从图鉴进入养成计划 |
| 账号、便笺、签到 | 使用国服米游社账号管理多个角色，按追踪项刷新便笺、配置提醒和系统后台任务。桌面卡可选名片背景，宽卡支持分页查看追踪角色 |
| 设置与数据 | 设置主题、界面材质、壁纸和前景动效，更新游戏数据，备份或恢复业务数据库与偏好 |
| 账号洞察 | 查看本地历史图表，使用已配置的端侧模型或自定义服务进行分析 |

[刷新祈愿](docs/WISH_REFRESH.md)时，屏幕中央会逐页展示本次取得的角色和武器。完成后窗口自动收起，祈愿菜单里可以查看「刷新结果」。如果界面提示记录已保存但读取失败，点「重试」只会重新读取本地档案。

### 离线使用

断网后可以继续查看已有的本地档案、图鉴和养成计划。便笺和角色资料需要核对当前记录的归属。公告、札记和活动日历可重用本次运行中已读取的内容，应用退出后这部分临时数据会消失。刷新、打开网页和首次下载仍需要联网。

- [成就宫格](docs/ACHIEVEMENT_BROWSING.md)可以搜编号、版本或描述，点开分类后继续看匹配项，返回后保留搜索词。外部应用可通过 `hutao://achievement/import` 请求打开系统粘贴入口。点粘贴才读取剪贴板，导入前可核对预览。确认后显示[写入进度](docs/ACHIEVEMENT_BROWSING.md#uiaf-导入进度)，开始最终保存前仍可取消。
- 在「祈愿记录 → [UP 历史](docs/WISH_HISTORY_OFFLINE_2026-10-05.md)」按名称或编号查角色和武器的历次卡池，无需登录。手机从详情返回后可以继续浏览搜索结果。
- 个人祈愿历史用徽标区分角色元素和武器类型。单条记录区分第二角色池，保底统计仍与第一池合并。在[祈愿总览](docs/WISH_HISTORY_OFFLINE_2026-10-05.md#祈愿总览的结果提示)长按物品或使用读屏，可核对抽数、保底和已知的 UP 结果。
- [周期回看](docs/CHALLENGE_PERIODS.md)默认选中最近一期有效战绩。没有战绩时，只自动预览当前开放期。缺少命座信息的幽境队员不会被标成零命。
- 在首页或日历中点开轮换材料。勾号表示当前计划中的角色或武器，点「只看当前计划」可缩小范围。再点图标可打开对应图鉴。
- [账号洞察](docs/INSIGHTS_CHARTS.md)可展开逐期读数。缺少的剧诗记录跳过，实际零枚星章保留。同一角色的中英文 UP 记录按物品编号合并统计。
- [角色图鉴](docs/WIKI_DETAILS.md)可连续输入完整姓名和筛选词，例如英文下搜索 `Kamisato Ayaka Sword`。手机上点开条目后再加载详情。技能说明保留分节、元素色和可点术语，武器详情强调精炼效果中的指定数值。
- [背包手动添加](docs/DATA_AND_INTERCHANGE.md#手动录入武器精炼)可以只选精炼阶数。切换档案会清空未提交的物品草稿。[同步项目库存](docs/CHARACTER_AND_INVENTORY.md#从背包同步项目库存)后，已打开的养成计划会更新材料缺口和树脂估算。
- 在「我的角色」打开角色快照。用 UID、快照编号或来源找到同一角色的不同记录，打开后可以查看装备、天赋和命座，或将目标加入养成计划。[复制角色资料](docs/CHARACTER_AND_INVENTORY.md)时，可根据已知等级和突破阶段补算缺失的武器属性并注明来源。没有快照时，也可直接从角色或武器图鉴规划。
- 「养成计划」可用[已保存的角色资料](docs/CHARACTER_AND_INVENTORY.md#用已有角色资料规划)离线准备目标。等级、突破和天赋要能核实，包含武器时还会核对装备。草稿确认后才写入项目。
- 在「材料统计」勾选「只看缺少」即可查看尚需收集的材料。不同种类的[经验书](docs/CHARACTER_AND_INVENTORY.md#经验书缺口)按经验值折抵，持有本数不变。树脂估算支持切换世界等级。旧计划出现「补算升级材料」时可先核对增量。
- 导入多档案 UIGF 时可搜索 UID、只看冲突或取消勾选全部冲突项。搜索不会改变已选档案。导出准备期间取消可保留所选 UID 和文件版本。

祈愿和颂愿的星级统计按本地图鉴核对物品 ID。出现差异时页面标明受影响的记录数，原始档案和导出的星级保持不变。

启动游戏使用用户配置的公开启动入口。移植范围排除胡桃云账号服务和注入功能。应用使用的游戏美术、静态 CDN 与第三方库按各自来源和许可使用。

## 桌面卡片

打开「实时便笺 → 桌面卡片」，优先查看树脂、回满时间和委托领奖状态。还可选派遣、洞天宝钱、周本折扣或参量质变仪，用滑动条调整名片背景。昵称和其他角色都可隐藏。角色没有可用昵称时，卡片用标题或角色序号代替。

「设置 → 外观 → 装饰卡片」提供纯名片、角色留影、时光名片和生日倒计时。每张可独立选角色、缩放和虚化。想只看插画时选 2×4 的纯名片，画面里没有文字或按钮。[尺寸、设置和离线使用](docs/DESKTOP_WIDGETS.md)

## 存储空间

在「设置 → 存储空间」查看下载目录。默认包名对应的路径是「文件管理 → 下载 → com.example.snaphutaoharmonyos」。应用首次启动后创建目录。文件管理器中的位置以设备返回的实际路径为准。

- **数据**保存离线原图，可选择「图标」「立绘与名片」或「全部」。下载前预估剩余流量，支持暂停、继续、离线校验和确认后按组移除。
- **缓存**保存浏览时按需取得的原图。可关闭「浏览时按需下载资源库原图」。这里的清理会移除所有分组中可验证的按需缓存，保留离线原图和导出文件。
- **导出**供手动导出的 UIGF、UIAF、UIIF 使用。默认由你选择保存位置。启用专属目录后，设置页可长按复制当前目录或本次运行最近导出的文件位置。其他应用可能读取这些文件。

「旧游戏数据版本」可扫描已不再使用的版本，确认后释放空间。当前版本、下次启动版本、回滚版本及仍被其他进程使用的版本都会保留。

若曾因系统目录不可用而将图片暂存于应用内，恢复访问后在存储设置中点「刷新」。选择「移至下载目录」即可迁移核验通过的图片。

**从 Windows 迁移**时，在首次设置、未登录的「我的角色」或设置的备份区选择完整的 `Userdata.db` 副本，查看并确认需要的档案。迁移不会切换账号。具体支持范围见[迁移说明](docs/DATA_AND_INTERCHANGE.md#从-windows-迁移)。

图鉴文字和预览图可离线显示。当前业务数据库、登录凭据、后台快照保存在应用私有区。完整备份含登录信息，始终另选保存位置。更多细节见[下载目录与资源验证](docs/DOWNLOAD_LIBRARY.md)。

## 从源码开始

| 分支 | 用途 |
| --- | --- |
| [main](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/tree/main) | 稳定版本。维护者从已验证的开发提交中选定同步点，发布时另建标签 |
| [dev](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/tree/dev) | 日常开发和 Windows 功能移植。想试新功能或贡献代码时从这里开始 |

```sh
git clone --branch dev https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS.git
cd Snap.Hutao.HarmonyOS
git status -sb
```

在 DevEco Studio 查看工程时使用 API 26 SDK。新环境需要根目录配置时可复制[无签名模板](ci/build-profile.ci.json5)为 `build-profile.json5`，保留已有本机配置。独立的 Windows 源码和数据仓仅用于对照与维护资源。

日常可以直接在 `dev` 提交。每次解决一个具体问题，带上相关回归和一小段使用或维护说明。提交前检查暂存区和隐私，做法见[开发约定](AGENTS.md)和[测试说明](docs/TESTING.md#提交前检查)。不要求每个改动开 PR。

构建、原生 Lint 和回归统一在 [GitHub Actions](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/workflows/ci.yml) 运行。推送 `dev` 或 `main` 会自动触发。下载开发包时，选取四个任务都成功的运行，取同一次的 `entry-unsigned-hap` 和 `build-evidence`，对照提交号、文件大小和 SHA-256 后再签名安装。

## 维护文档

- [移植进度与待办](docs/PORT_TODO.md)列出真机复测步骤、两端对应实现和分项 CI 结果。
- [Windows 移植核对表](docs/PORT_PARITY.md) 按上游源码、命令和鸿蒙入口列出对应关系及回归范围。
- [从 Windows 迁移](docs/DATA_AND_INTERCHANGE.md#从-windows-迁移) 可在设置的备份区选择完整的 `Userdata.db`，确认导入国服祈愿、颂愿、成就、养成项目与库存、离线背包、圣遗物评分方案、角色快照和三种周期战绩。
- [工程架构与模块地图](docs/ARCHITECTURE.md) 给出目录、页面入口、状态和持久化归属。
- [数据与文件交换](docs/DATA_AND_INTERCHANGE.md) 说明档案身份、文件格式、备份恢复及游戏数据更新。
- [维护者交接](docs/HANDOFF.md) 收录分支同步、CI 验证和后续复测事项。
- [贡献约定](AGENTS.md) 记录 ArkTS、界面材质、资源和仓库操作约定。
- [文档索引](docs/README.md) 收录各领域专项说明和历次移植记录。

账号凭据保存在设备安全存储中。**整库备份包含可恢复的游戏登录凭据**，请自行保管备份文件。签名、个人导出、真机截图及调试日志归入本地目录。

## 来源与许可

应用代码使用 [MIT 许可证](LICENSE)。感谢 [Snap.Hutao](https://github.com/DGP-Studio/Snap.Hutao)、[Snap.Hutao.Remastered](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered)、[Snap.Metadata](https://github.com/SnapHutaoRemasteringProject/Snap.Metadata) 和 [UIGF 组织](https://uigf.org/)。游戏数据更新由[独立数据仓](https://github.com/aichi-chishan/snap-hutao-data)维护。第三方代码许可见 [rawfile/licenses](entry/src/main/resources/rawfile/licenses)，图鉴背景和美术来源记录在 [rawfile/wiki](entry/src/main/resources/rawfile/wiki)。本项目为社区作品，与米哈游和 HoYoverse 无隶属关系。
