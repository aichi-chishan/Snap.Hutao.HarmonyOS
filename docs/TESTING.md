# 测试与验收

## GitHub CI 构建验收

独立开发分支推送后使用 `gh workflow run ci.yml --ref <分支名>`。核对运行的提交 SHA 与待测分支一致。验收时检查四个任务的实际结果，跳过原生任务的运行无法验证 ArkTS、资源和 HAP。

- `Offline behavior regressions` 在 Node.js 24 运行离线模型、交互和数据库测试。每套独立运行，出错后继续其余套件。子进程超时、异常退出或非零退出均使整个任务失败。按套件限制日志大小，避免将包含内嵌模块的超长堆栈写入报告。`Repo invariants` 检查配置、仓库边界和隐私项。
- `Lint (0 errors gate)` 在任务日志列出前 200 个诊断的位置和规则名，完整记录保留在 `lint-evidence`。查看 `native-lint/summary.json` 和完整报告，并结合扫描日志判断工具本身的异常。
- `Build unsigned debug HAP` 用 [打包脚本](../ci/bundled_text.py) 将已跟踪的应用文件复制到独立目录，使用 CI 无签名配置。按用途拆分 `metadata/locale_*.json`，分离角色基础表与语言表中的语音和故事。技能参数和背包材料按语言压缩。每个压缩块均有长度约束。[预览图生成](../ci/managed_assets.py)在独立暂存目录进行，不修改原始文件。应用读取路径见 [BundledText](../entry/src/main/ets/data/local/BundledText.ets) 和 [HarmonyOS zlib 接口](https://developer.huawei.com/consumer/en/doc/harmonyos-references/js-apis-zlib/)。
- [包校验器](../ci/check-hap.py) 验证 CRC、API 26、设备类型、包名与版本、调试模式、入口字节码、构建提交号、45 份语言文件与一份基础角色表的解压内容。另按[参考表清单](../ci/bundled_text.py)核对 27 份独立 JSON 资源，要求每张表只出现一次且与仓库原文逐字节相同。统计见 `packedText.references`。还逐个核对原图清单、预览图编码及尺寸、纯下载资源不入包、其余随包图片与源文件一致，并从三张源表复算[祈愿星级索引](../ci/wish_ranks.py)。构建任务日志中的 `Verified HAP` 行给出已验证的提交、包体字节数和 SHA-256。下载同一运行的 `build-evidence`，其中 `native-build/hap.json` 的 `sourceRevision`、`sha256`、`bytes`、`packedText` 和 `images` 分别对应提交、未签名包摘要、HAP 本体字节数、文本和图像资源统计。用 `entry-unsigned-hap` 附件解压后的 HAP 核对摘要，外层下载 ZIP 的大小与摘要不同。

在 API 26 设备复测压缩包时，先在简中、英文下离线冷启动，查看角色技能、特色料理、游迹和背包套装，再展开语音与故事。测试读取过程中切角色、切换语言和离开页面。大文件边界可用泰文表补测。CI 的 zlib 替身回归及 HAP 字节比对无法覆盖设备资源管理器和原生解码行为。

## 主机回归

在仓库根目录运行 Node.js 24。测试编译实际的 ArkTS 业务方法、模型和页面事件，并使用 SQLite 或系统 API 替身覆盖导入、计算、切换和取消等分支。

```powershell
npm ci --prefix ci --ignore-scripts
$env:TYPESCRIPT_PATH = (Resolve-Path 'ci/node_modules/typescript').Path
node tests/run.cjs
```

Linux 和 macOS 可执行 `TYPESCRIPT_PATH="$PWD/ci/node_modules/typescript" node tests/run.cjs`。已安装依赖后，整套主机回归可离线运行。单独运行某个 `tests/*.cjs` 或 `tests/*.mjs` 可缩短定位时间。例如，`node tests/gacha-logical-records.cjs` 覆盖 64 位 ID、历史重复、命名空间和超过十万条的分页边界。新增套件会由 [run.cjs](../tests/run.cjs) 自动发现。

## 原生验证

1. 使用 [API 26 工程模板](../ci/build-profile.ci.json5) 初始化新检出的本地构建配置，执行 `ohpm install --all`。
2. 运行 `hvigorw assembleHap --mode module -p module=entry@default -p product=default --no-daemon`。Windows 使用 `hvigorw.bat`。本地签名配置控制签名包的生成。
3. 在无签名构建环境执行 `python ci/check-hap.py entry/build/default/outputs/default/entry-default-unsigned.hap`，校验包完整性、最低/目标 API 与设备类型。
4. 原生 ArkTS 本地用例见 [entry/src/test](../entry/src/test)，设备侧用例见 [entry/src/ohosTest](../entry/src/ohosTest)。在 DevEco Studio 选择对应测试运行配置。

[CI](../.github/workflows/ci.yml) 在推送到 main 或提交 PR 时运行主机测试和仓库检查。独立分支可用 `gh workflow run ci.yml --ref <分支名>` 手动触发，核对运行的提交 SHA 与分支最新提交一致。配置了 `DEVECO_CLT_URL` 的仓库还会运行原生 lint 和无签名 HAP 构建。工具源及摘要固定在 [install-clt.sh](../ci/install-clt.sh) 与 [verify-clt.py](../ci/verify-clt.py)，lint 验收使用 [run-native-lint.cjs](../ci/run-native-lint.cjs) 的完整扫描报告。

### 2026-12-16 离线移植验证

[GitHub CI 运行 49723328807](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49723328807)验证了提交 `6786346`，104 套主机回归、仓库约束、原生检查与未签名 HAP 构建均通过。原生检查有 16 条性能建议，未发现错误。查询、回调和数据行数用于发现重复工作。设备上的帧率、耗时和触控体验仍需单独测量。

| 场景 | CI 行为证据 |
| --- | --- |
| 养成计划 | [1,024 个目标](../tests/cultivation-planning.cjs)下，200 次无关更新没有重新筛选列表。世界等级 5–9 的结果逐个与完整重算比对，切换时数据库查询和元数据读取均为 0 |
| 跨 90 级补算 | [确认面板](../tests/inventory-page.cjs)覆盖确认、取消、离开、切项目和恢复。SQLite 回归核对同一角色的独立目标、摩拉已备齐标记、库存保留和中途写入失败整批回滚 |
| 离线角色 | [1,024 份快照](../tests/character-archives.cjs)按 UID、编号和来源筛选。只打开 1 份时执行 1 次明细查询。旧删除确认在同编号数据被还原后失效，列表读取失败后重试保留筛选 |
| 首页祈愿 | [1,024 个档案](../tests/home-loading.cjs)首次只读 1 份明细，翻到另一页再返回累计读 2 份，只更新 1 个已加载槽位 |
| 设置中的祈愿档案 | 1,024 个档案、200,000 行、100,000 条逻辑记录的样本，列表汇总执行 1 次查询，读取 0 份档案明细。另测异构重复和冲突 |
| 祈愿文件 | [七个 UIGF 版本](../tests/uigf-background.cjs)分块输出与同步输出对比。分别验证取消导出、取消未提交的导入、筛选隐藏的冲突以及重新确认 |
| Windows 迁移 | [数据库副本](../tests/windows-archive.cjs)和[角色档案](../tests/character-archives.cjs)用合成数据测试。取消后本地表无部分行，重试不重新打开文件，提交阶段不再接收旧取消事件 |
| 存储 | [文件目录回归](../tests/download-library.cjs)检查偏好写盘失败回滚、两个面板同步、旧目录提示失效、同名目录切换与并发导出不覆盖。[清理回归](../tests/download-library-panel.cjs)核对分组、数量和大小变化后旧确认失效 |

#### Windows 源码对照复测

完整的[逐项清单](PORT_TODO.md)保留各轮源码位置、异常条件和验收记录。[第二轮验证](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49731803198)通过 107 套回归。以下数字来自实际方法、模拟数据和 SQLite，不能换算成平板上的帧率或启动耗时。

| 目标 | GitHub CI 证据 | 设备复测重点 |
| --- | --- | --- |
| 成就勾选 | [2,000 条样本](../tests/achievement-page.cjs)连续切换 3 次，未重读整档，只创建 3 个新行对象。2 次单行通知、1 次结构变化。[查询计划](../tests/uiaf.test.mjs)使用档案和成就两列查找目标 | 仅未完成、未完成优先和委托筛选中勾选，确认排序、奖励、进度及撤销同步。打开右键菜单后切档，旧操作应失效 |
| 祈愿收藏 | [4,096 个条目](../tests/gacha-collection.cjs)分组时逐项读取一次星级。按 4 列请求前 3 行只访问 12 项。改变列数无需再查星级 | 对比未获得、获得一次和多次的徽标及读屏。对比有、无完整期次的 UP 间隔。选择另一份同总数档案，检查数量和语言刷新 |
| 周历与活动 | [两个项目、2,048 个目标、6,144 条材料](../tests/backup-sqlite.cjs)使用 2 次查询。[日历](../tests/calendar-ledger.cjs)检查日期切换、用户选日和失效的读取 | 在全局 UTC−5 和项目 UTC+8 交界处离开页面，修改项目再返回。失败后不应出现周日全部开放的假象，未确认时区时仅保留相对倒计时 |
| 首次设置与空间统计 | [缓存](../tests/media-cache.cjs)用 10,000 个模拟文件检查隐藏、失效和部分读取。滚动离开、退到后台、隐藏路由和销毁面板均无后续读取 | 查看原图索引重试，确认不会开始下载。检查媒体清理完成后占用更新，耗时过久时提示未统计完。单次系统读取自然结束后才会确认中止 |
| 首页与公告 | [便笺](../tests/daily-note-clock.cjs)检查角色重排，[兑换码](../tests/redeem-code-sheet.cjs)用模拟粘贴板处理拒绝和迟到事件 | 320 vp 下核对长文换行、复制成功或失败、Esc 与系统返回。时间提示不能禁用复制。切换账号后迟到的便笺翻页不能改变当前显示 |
| 期次统计 | 同一[期次测试](../tests/gacha-collection.cjs)中，32,768 条重复祈愿调用期次查找 32,768 次，只形成一个计数条目 | 双角色池和集录切换，核对五星和四星分组、同次数顺序、溢出数和返回位置 |
| 图鉴术语 | [爱可菲、伊法、杜林与阿贝多](../tests/wiki-term-descriptions.cjs)覆盖技能、被动、命座、特殊效果与带参数专名。包括并发读取、失败重试、跨语言回填和循环引用 | 关闭网络后从爱可菲第一命打开「低温烹饪」，继续查看「即兴烹饪模式」。逐层返回时保持角色、技能与等级。窄窗检查长描述、按钮和滚动边缘 |
| 养成局部更新 | [1,024 个目标](../tests/cultivation-planning.cjs)两次备齐切换用了 6 次查询，只更新 2 行 | 结合材料库存、合成抵扣、同级突破和部分元数据失败，检查树脂总数及缺失说明。搜索隐藏材料后不应提交旧编辑 |
| 评分、突破与图标 | [角色资料](../tests/character-relic-display.cjs)核对圣遗物 75544 的完整图标名、未知与已知零阶。[色标](../tests/reliquary-scale.cjs)核对半分取最近偶数和深浅色 | 切换评分方案、明亮壁纸和大字号。观察单件、总分及未激活词条，核对角色页的出现次数与背包强化数相差一次。原生叠色的中间色舍入待实机比对 |

#### 深浅色适配报告

- **适配结论**　应用保留跟随系统、浅色和深色。新面板沿用 [UiSurface](../entry/src/main/ets/common/UiSurface.ets) 的卡片、按钮、输入框和弹层材质，滚动边缘由原生控件处理。
- **工程检查与改动**　[浅色](../entry/src/main/resources/base/element/color.json)和[深色](../entry/src/main/resources/dark/element/color.json)使用同名资源。离线角色、养成计划、祈愿与存储面板采用资源色。应用内图片优先使用生效的数据快照，桌面卡继续依赖随包图片。
- **高性能切换说明**　[模块配置](../entry/src/main/module.json5)已启用 `configColorModeChangePerformanceInArkUI`。符合条件的颜色变化可通过资源和属性更新回调完成，减少整页重新执行。会改变内容的分支仍需要可观察状态。详见[主题验证方法](THEME_2026-12-14.md)。
- **验证结果**　[材质回归](../tests/ui-material.cjs)检查色值、对比度样例和原生渐隐属性。[界面事件回归](../tests/offline-panel-actions.cjs)调用实际绑定的方法及资源，覆盖简中和英文。这些检查无法验证真实壁纸上的合成效果。

#### 下次 API 26 设备复测

在 320、360 vp 窄窗、720 vp 壳层切换、内容宽 839/840 vp 和 1,200 vp 上复测。每组先离线，以简中和英文分别冷启、修改字号、切换深浅色与普通或高级材质。

1. 未登录打开「我的角色」，从现有数据副本导入一份快照。用 UID 和 `#编号` 查找，切换来源并退出。核对同一 UID 多份快照不会混用。中途取消一次导入，再从保留的预览重试。检查弹窗从单列到双列及返回时的滚动位置。
2. 建立长养成计划，收起材料、搜索、滚动到头尾并切项目。复验 89→95 只补 28 本经验书和 112,000 摩拉的旧计划样例。用备份副本检查确认、取消和重复打开。真实项目中有其他差异时应跳过。
3. 背包档案名使用长中英文文本，在窄窗横滚工具栏。清空筛选后确认排序未变。预览库存同步期间尝试改项目和替换开关。
4. 导出前取消一次，再导出 UIGF、UIAF、UIIF。核对提示中的文件名、文件管理器内容和设置页长按复制的路径。关闭开关并重启，确认下次使用系统选择器。
5. 在图鉴横竖屏切换、滚动离开、解码失败和设置清理后查看图片。确认后台迟到的请求不能切换角色或重新写入已清理的媒体缓存。

6. 在图鉴选中条目后长按或右键另一条目，确认创建草稿对应按下的目标。输入五个条件后用退格选中筛选词，左右键和 Delete 操作不应打断中文输入法。输入「草史莱姆」，与「大型草史莱姆」区分。切换名片并滚过一屏，核对标题、全文、回顶及减少动态效果。
7. 未先打开图鉴，直接读取剧诗与幽境历史，检查本地图标、无法消歧的怪物名和独立徽章等级。等级未知不应显示为零。
8. 使用测试档案核对设备首次升级后仍能读取全部成就，保留同 ID 的历史行。只有最后一条记录参与勾选，导出备份保持数据结构 10。检查存储页移出视口、刷新时迟到的大小和重新进入时的失败重试。

### 近期专项复测

- [随包文本](../tests/bundled-text.cjs)与[生产读取](../tests/game-metadata-localization.cjs)在 GitHub CI 中串联实际打包脚本和 ArkTS 读取器，核对完整字节、分表、截断、混淆表名、并发共享、迟到结果和重试。日志里的 `Avatar expanded bytes` 是解压输出，不表示内存峰值或首帧时间。
- [更新回归](../tests/game-data-cohort.cjs)的 `HOST_COHORT_REUSE` 统计模拟快照中的文件正文请求，不包含清单和分支解析。还覆盖空间不足、修改源、坏文件、批量回读失败、用户取消、回滚与下次启动。
- [Windows 迁移](../tests/windows-archive.cjs)用合成 SQLite 库验证历史查询池零值、跨 UID 和普通祈愿、颂愿的同号记录。核对源文件不变、重复点击、预览列表复用和 UIGF 4.2 回读。分批写入的档案需验证取消回滚和复用预览重试。最终提交开始后旧取消事件不再生效。导入完成后从[周期页](../tests/challenge-period-display.cjs)免登录回看，确认不出现账号刷新入口。
- [材质回归](../tests/ui-material.cjs)检查纵向渐隐依赖和标题栏的剩余布局空间。设备上核对手动切换材质档位、列表滚到边缘时父窗口接手、系统大字体和小窗底部可达性。
- [首次设置](../tests/first-use.cjs)与[原图管理](../tests/download-library.cjs)覆盖偏好提交失败、取消、重入、分组、并发取图、暂停释放、同名冲突、私有暂存恢复和临时目录。真机复测用户数据时只做校验和取消确认。
- [祈愿星级](../tests/wish-ranks.cjs)、[祈愿明细](../tests/uigf-background.cjs)用真实 SQLite 验证展示值、档案值和导出值，覆盖混合卡池及超长 ID。
- [图标与名片](../tests/meta-icon-lifecycle.cjs)、[服装立绘](../tests/costume-art-lifecycle.cjs)分别模拟可见性变化、前后台、复用和解码失败。真机检查页面下方名片、快速滑动相邻人物、滚出后返回和断网回退。
- [命座](../tests/avatar-skill-parameters.cjs)、[图鉴命座](../tests/wiki-avatar-constellations.cjs)、[掉落品质](../tests/wiki-monster-drops.cjs)对照随包资料。切换布局与迟到回调见[图鉴导航测试](../tests/wiki-route-ownership.cjs)。
- [挑战](../tests/challenge-period-display.cjs)区分个人战绩和统计，检查切期、旧档和未公开的战斗明细。库存和背包见[养成计划](../tests/cultivation-planning.cjs)与[新增材料](../tests/backpack-materials.cjs)。

[12 月 15 日平板与 CI 验收](DEVICE_VALIDATION_2026-12-15.md)记录覆盖安装、分组下载、图鉴按钮和周期战绩复测。[12 月 14 日平板验收](DEVICE_VALIDATION_2026-12-14.md)保留安装包瘦身、旧文件扫描和嵌套滚动的原始对照。

### 2026-12-13 平板验证

参见 [API 26 真机记录](DEVICE_VALIDATION_2026-12-13.md)。覆盖系统文件选择、六类只读迁移预览、跨 UTF-8 分块的库存文件、宽屏窗口定位和三轮切页内存抽样。[样本生成器](../scripts/device-samples.cjs)只创建新的测试目录，不读取用户数据库。[GitHub CI](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49091776258) 已通过 89 套主机回归、仓库检查、原生 Lint 和 HAP 构建。

### 2026-11-16 验证记录

干净源码检出通过 76 套主机回归。本地 DevEco 完成 API 26 原生构建，未签名 HAP 通过 CRC、最低/目标 API 与设备类型校验。Windows DevEco 的 lint 汇总为 0 个错误、39 个警告、2 项建议。

GitHub 上的 Linux 回归、仓库检查和无签名 HAP 构建通过。原生 lint 的 CLT 26.0.0.821 扫描日志列出 301 个文件，其中 49 个文件出现内部 `getDeclaringMethod` 异常，另有 18 条规则注册错误。CI 保留失败状态和 `lint-evidence` 附件。更新 Linux 工具链后，可比较其 `lint-scan.log`、`lint-report.json` 与本次结果。[CI 运行与附件](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/43863903424)

## 交互复测

| 场景 | 观察点 |
| --- | --- |
| 冷启动、首次进入页面、返回 | 分开观察系统首帧、本地数据首次展示、后台数据补齐。快速切换或退出后，旧回调不能覆盖当前账号和选择 |
| 壳层及外观 | 手机底部页签、平板侧栏、分栏和菜单在各窗口宽度下可用。系统栏不遮挡工具栏，主题和材质强度切换即时可见 |
| 深浅色与主窗口 | [深浅色适配报告](THEME_2026-12-14.md)记录三态切换、二合一状态栏、旧回调失效、安装包字段与设备复测口径 |
| 路由入口 | [注册入口检查](../tests/page-entries.cjs)核对所有页面只有一个私有入口，逐页执行独立窗口返回处理及隐藏、重新显示转发。祈愿历史页在独立路由、侧栏和底部页签中验证过期事件与取消计时，见[祈愿历史回归](../tests/wish-history.cjs) |
| 当前窗口路由 | [导航回归](../tests/desktop-navigation.cjs)模拟两个互不共享路由的窗口、连续点击和跳转失败。页面通过 [UIContext.getRouter](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-references/arkts-apis-uicontext-router/) 读取参数、跳转与返回。[API 26 回归](../tests/api26-compatibility.cjs)还核对验证响应的 UTF-8 解码与日志脱敏 |
| 窗口缩放与折展连续性 | 在宽屏打开背包、成就、图鉴、挑战详情或便笺关联的启动配置页，保持输入或选择状态，将窗口从 840 vp 以上缩至 719 vp 再展开。没有对应手机页签时，仍显示原页面并收起侧栏。返回先退出详情。首页、祈愿与便笺在跨断点后按语义恢复底部页签。CI 验证[页面选择、过期回调和返回顺序](../tests/desktop-navigation.cjs)。真实折叠屏的焦点、滚动位置和输入法状态还需实测 |
| 键盘与读屏 | 在 720–839 vp 手动展开侧栏，改变高度和同区间宽度，检查展开状态。用 Tab 和上下键走过全部 17 个入口，检查滚动至末尾后能进入固定账号和设置按钮。折叠后朗读名称和选中状态，Enter 和空格各触发一次。F6 在侧栏和内容间移动焦点。焦点位于首页或便笺内容区时用 F5、Ctrl+R 刷新，在兑换码遮罩、便笺设置输入框和其他页签内复测无后台刷新。Esc 收起首页兑换码遮罩。见[键盘回归](../tests/desktop-navigation.cjs) |
| 角色与养成快捷键 | [键盘导航](../tests/desktop-navigation.cjs)检查侧栏和内容区 Ctrl+F。手机窄窗从角色详情回退到筛选框，养成页在计划和候选框之间切换。弹窗、语言输入法组词和页面离开期间不抢焦点。 |
| 旧游戏数据版本 | [临时目录回归](../tests/game-data-cohort.cjs)模拟两个长期读取者、覆盖更新、切源或回退、目录冲突、替换与暂停。只用独立测试目录验证。设备复测确认框所列数量和大小、后台取消以及清理后的回滚。 |
| 下载目录 | [目录及下载测试](../tests/download-library.cjs)在临时目录验证下载授权、并发、停止、恢复、源文件损坏、散列、同名保护和限定格式导出。设备用「设置 → 存储空间」查看目录，缓存与离线原图分别统计，覆盖安装后复测并检查文件摘要。见[目录说明](DOWNLOAD_LIBRARY.md) |
| 滚动和材质 | [材质回归](../tests/ui-material.cjs)检查主题、控件、输入框、弹层和内嵌列表。平板应额外核对首尾及中段像素和实际触摸位移。自动化树中有文字不等于可见，检查卡片滚到底能平滑交给外层 |
| 祈愿 | 在已有测试档案中分别刷新常规祈愿与颂愿，检查每池结果。导出到新文件后重新预览，总数、池分类与唯一 ID 一致 |
| 挑战历史与洞察 | [SQLite 回归](../tests/challenge-period-display.cjs)验证三种挑战各一次查询，深渊仅查询摘要列，剧诗仅取最近 12 期，幽境各难度独立保留最近 12 期。检查损坏单期不抹掉其他有效点，打开详情仍能看到完整队伍 |
| 首页成就卡 | [SQLite 回归](../tests/uiaf.test.mjs)覆盖 100 份档案、空档案、同一成就的多行记录和同一秒的排序。核对每轮两次查询、游标提前退出、成就页完成度和首页奖励一致。删除或切换写入失败时原档案与选择保持不变 |
| 养成选择与编辑 | [候选、分组与事务回归](../tests/cultivation-planning.cjs)覆盖 122 名合成离线候选、筛选后批量编辑、同编号武器、501 项覆盖及确认期间的并发变更。真机复查中英文搜索、勾选头像、键盘展开后切组、嵌套滚动交接和输入焦点。覆盖移除只用可丢弃的测试计划。 |
| 成就、养成与背包 | 切换档案、同类多选/跨类筛选、编辑与取消、既有数据导入及再次导出。对破坏性操作使用专用测试档 |
| 实时便笺 | 核对所追踪角色、阈值、树脂和派遣数值、刷新时间。开启自动刷新后退后台再回来，只补过期项。切换桌面卡名片背景和无背景，在 2×2、2×4 卡片上核对角色归属与立即刷新。检查用户取消系统管理面板和系统不支持时的提示 |
| 多角色桌面卡 | 同时添加两种尺寸。默认角色、同一账号下另一角色和另一个账号分别刷新，移除追踪、切换账号、退出登录。小卡只显示选中角色。宽卡固定主角色，点击页码循环查看其余五个槽位。检查翻页不联网、快照更新后回到第一页且不残留旧昵称。刷新超过六个角色后仍保留默认角色。用延迟的系统回调复测注销后的纠正推送。参考[卡片状态变量迁移](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/arkts-v1-v2-migration-card/) |
| 祈愿摘要 | 用大档测试列表、方块和角色合并视图。宽屏单卡滚动，窄屏滚到首尾能交还页面滚动。鼠标悬停应显示对应的物品名和时间。检查等量替换、切换语言和深浅色后姓名、保底、计数和颜色。见[十万条摘要回归](../tests/offline-gacha-access.cjs) |
| 祈愿多档与历史 | 从首页翻到非默认 UID 并进入祈愿，核对本次打开的归档和默认角色。分别测试无登录、相同总数替换、301/400 同期开池与重叠时间。对比总览和历史计数。使用专用测试档核对设置入口的 UIGF 预览、取消和回读 |
| 离线背包 | 添加多词后叠加品质筛选，切换语言和分类，检查可删除条件与重置。用同一实例位置、仅改变锁定或精炼的 UIIF 替换测试档，复查列表和详情。用窄窗、宽窗和键盘分别提交搜索 |
| 更新入口 | 同时检查首页与设置的资源下载、取消、重试、待重启状态。手动打开应用更新的历史记录，确认查看旧版不改变当前频道可用的新版或跳过目标 |
| 提交与文件变更 | 在更新页直接进入构建记录，再选择发布版本并打开变更面板。依次启动不同构建 A、B、B、A，检查上次不同构建依次为空、A、A、B，跳过未标记包。核对当前和上次构建、发布版、两种比较范围的切换、按目录返回、分页重试、取消、无文本补丁和宽窄屏切换。无构建标识时只显示发布版提交。列表及变更文件使用 [GitHub Commits API](https://docs.github.com/en/rest/commits/commits)，比较页按提交时间从旧到新返回，面板把新提交排在前面。达到显示上限时从 GitHub 入口查看原始变更 |
| 文件原文 | 点击“查看完整文本”后按[文件内容接口](https://docs.github.com/en/rest/repos/contents)读取选定提交和第一父提交，改名取旧路径，新增和删除各读一侧。核对原文视图不把加减号染色、上下文中的相同段落以及两次快速改选或退出时没有串页。每侧限 256 KiB、12,000 行、单行 8,192 个 UTF-16 码元，仅预览支持的 UTF-8 文本。仅当各段补丁和未改行一致时才提供完整上下文 |
| 本地背景 | 选择、替换和清除图片目录。根据 [fileShare 的授权说明](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-references/js-apis-fileshare/) 核对临时读取、持久读取、取消激活、撤回旧授权。用单图目录测试暂时不可读后恢复，三图目录连续验证两轮无遗漏。视频选择器与导入共用 MP4、MKV、TS 清单。验证短拷贝、空间不足、保存失败和切换来源时旧列表完整。清空列表应保留原件和已有私有副本 |
| 每日签到 | 用测试账号核对补签确认框的 UID、米游币消耗和剩余次数，验证取消和返回。切换角色后检查旧数据立即清空，官方页返回后按当前角色刷新。补签信息不可用时应能单独查看签到状态并重试。涉及扣币、过期确认和请求乱序的用例由 [离线回归](../tests/sign-in-session.cjs) 用替身验证 |
| 便笺语言 | [展示回归](../tests/daily-note-labels.cjs)遍历基础资源与 15 个语言目录，用统一时刻核对原始状态、估算与过期、复数值参数和无数据回退。实机复测长文本、窄卡片、副标题换行和通知半窗滚动 |
| 账号列表与角色 | [SQLite 回归](../tests/backup-sqlite.cjs)用 128 个账号核对同 UID 隔离、空角色、孤立记录、读取次数与异常释放。[会话回归](../tests/account-session-ownership.cjs)检查并发共享读取和切换、排序、失败后的失效 |
| 便笺通知设置 | [设置回归](../tests/daily-note-tracking.cjs)检查写入失败、连续修改和重新打开。系统代理提醒开启时只读取追踪角色的缓存，不会主动请求服务器或发送 Webhook。回退到上次成功保存的阈值后，桌面卡片和首页仍按原条件显示 |
| 系统代理提醒 | [代理提醒回归](../tests/daily-note-reminders.cjs)用模拟的系统接口验证同 UID 多账号隔离、队列合并、关停与移除、恢复备份、最后一次发布迟到、部分失败清理、权限拒绝以及跨秒时间校正。真机需另验进程退出后触发和系统额度 |
| 历练点 | 在每日委托行打开详情，核对小数点数、每档进度与六种奖励状态。切换到未开放角色、刷新后移除追踪、切换账号和后台跨重置时间。只在快照允许时显示入口。计时归零应提示复核，不改点数。见[解析](../tests/daily-note-recovery.cjs)和[详情归属](../tests/daily-note-clock.cjs) |
| 便笺倒计时 | [固定时间快照](../tests/daily-note-recovery.cjs)检查旧时间戳、真实秒数、无效数据和两小时过期边界。[可见性回归](../tests/daily-note-clock.cjs)执行首页和便笺页的生命周期方法，核对切换同 UID 的不同账号、列表滚动、后台、路由遮挡、卡片移除与页签预加载。真机复测时检查秒数、派遣进度、过期文字和读屏说明，核对计时不会触发联网或增加通知 |
| 活动倒计时 | [日历回归](../tests/calendar-ledger.cjs) 覆盖同一时刻的首页卡片、活动与公告共用时钟、离开和恢复、服务器午夜、同 ID 状态刷新以及[紊乱爆发期](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Web/Hoyolab/Takumi/GameRecord/ActCalendar/ActHardChallenge.cs)结束后恢复整期倒计时。设备复测时核对系统时区与项目时区不同、夜间跨日及卡片长文案 |
| 周历和图鉴跳转 | 在首页及日历页选择非今天的日期，点击生日角色、天赋书或武器材料的使用者，核对图鉴目标。增删培养目标后复查周历高亮，切换语言后核对打开的材料详情 |
| 挑战和图鉴 | 切换期次、层/间、阵容和统计，比较已记录战绩与公告数据。图鉴检查属性等级、突破前后、技能与掉落。快速拖动等级滑条并切换对象，验证最后一次选择生效。连续切换角色和服装，检查横版立绘缺失时的竖版回退 |
| 图鉴头像和技能 | [路由与生命周期](../tests/wiki-route-ownership.cjs)覆盖预读不改变当前选择、旧滑动回调、技能失败后重试和暂时不可测的宽度。[参数表](../tests/avatar-skill-parameters.cjs)核对 15 种语言中角色、技能顺序和各级数值，单次失败后允许重读。真机还需复核服装名横向滚动 |
| 授权粘贴 | [UIAF](../tests/achievement-page.cjs) 和[手动祈愿链接](../tests/offline-gacha-access.cjs)检查菜单不读剪贴板、系统拒绝、切换档案、手动修改、取消及退出。实机使用合成样本验证 [PasteButton](https://developer.huawei.com/consumer/cn/doc/harmonyOS-references/ts-security-components-pastebutton/) 点击授权。祈愿链接默认掩码，确认导入前不查询。成就仍需选择合并策略 |
| 角色资料 | [多语言回归](../tests/game-metadata-localization.cjs)核对 122 名角色的元素来源标题、解锁后命座、神之心优先级与稀疏覆盖。切换语言时应同步变化，角色筛选和养成引用仍使用原始元素 |
| 图鉴搜索 | 用中文原名、当前语言名称和怪物头衔查找。对比点选候选和回车提交关键词，核对同名怪物、五项上限、移除筛选、切换语言和窄窗返回列表 |
| 本地图片 | 用触屏长按、鼠标右键和键盘分别检查图鉴立绘、名片大图、缓存图标和祈愿横幅的[系统图片复制](https://developer.huawei.com/consumer/cn/doc/harmonyos-references-V14/ts-basic-components-image-V14)。核对横滑与单击、深色遮罩、缺图与网络直连图。使用布伦妮或缺失名片的测试数据检查文字和图标回退 |
| 名片天赋 | [页面操作](../tests/character-page-actions.cjs)与[实际参数表](../tests/avatar-skill-parameters.cjs)检查等级分解、特殊效果、未知值、切换语言与关闭后的迟到结果。真机点击三种天赋，核对命座加成只计一次、重试和返回层级 |
| 角色快照 | [快照回归](../tests/character-archives.cjs)覆盖 Windows 同 UID 独立副本、损坏记录隔离、当前缓存手动另存、迟到读取、变更后删除保护和事务失败。真机检查离线时进角色页打开快照，筛选并导出文本，切换到同角色不同等级的快照，核对武器和词条。从快照发起单项和组合养成，核对未知值补录、批量跳过条件、无网络请求与保存前预览。再退出快照并验证在线账号及角色归属不变 |
| 评分方案迁移 | 核对七项权重、同名不同编号的方案、预置默认项与角色关联。预览后更改本地选项再确认，复核已有选择不被覆盖。检查无角色关联表的旧库及损坏或已删除的方案。写盘失败时保留后来修改的选项并还原本次写入的其余键 |
| Windows 迁移 | 选取脱敏的 Windows 完整数据库副本，检查只读选择、取消、替换文件、同名档案与跨批次回滚。选择前后源文件摘要一致，账号、设置及原有成就档案不变。验证本机文件选择授权和长路径失败提示。导出 UIGF 和 UIAF 回读核对长编号、400 池、活动颂愿、未完成进度与奖励状态。养成计划核对 A、E、Q 三项天赋、同级突破、无等级输入的旧计划、零库存与项目时区。离线背包验证无自动 UID、64 位实例、两把同名武器、选中档案不变、旧数据库可用列、待生效词条不计分及 UIIF 回读。挑战分别检查同号不同玩法、同号不同角色与区服、同档冲突和保留已有战绩。见[两库测试](../tests/windows-archive.cjs) |
| 备份和资源 | 在专用测试账号验证备份恢复及中断重试，比较实际记录和偏好。验证素材更新成功后的下次启动与回滚 |

性能对照的采样口径和已有结果见[维护者交接](HANDOFF.md)。
