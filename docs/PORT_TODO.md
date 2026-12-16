# Windows 源码差距与移植 TODO

对照 [Windows 社区重制版 ae39e13cf](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/tree/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb) 和 [鸿蒙 1414d1e](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/tree/1414d1eec55ce730b04903588c94ef11d151df87)。下文链接固定到核对时的源码，方便在后续改动后复现原始差距。已有的[命令核对表](PORT_PARITY.md)覆盖 63 个文件中的 240 条命令。这里补查视图绑定、边界行为、数据和渲染成本。

**当前进度**　已通过 CI 16 / 17 项，设备交互待实测。

## 执行顺序

1. 先做 P1。先验证数据归属和计算，再接入界面，最后补行为回归与长列表样本。
2. 完成对应 P1 后推进同一模块的 P2。维持国服范围、简体中文与英文优先、API 26 和版本 2.0.1.0。
3. 仅在 GitHub CI 的离线回归、仓库约束、原生检查和 HAP 构建均通过后勾选。设备复测单独记录。CI 的行数、查询次数和回调计数只证明所测路径，无法代替实际帧率或视觉验收。

胡桃云与注入不在移植范围。Windows 的 [PullPrediction](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/GachaLog/Factory/PullPrediction.cs#L23-L37)使用云端分布数据，继续保留原有占位。无需登录即可用的档案、图鉴和养成是本批重点。

## P1 功能与数据一致性

- [x] **01 · P1 · 祈愿期次直接显示 UP 收获**
  - Windows 的[期次列表](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/GachaLogPage.xaml#L230-L296)、[按次数排序](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/GachaLog/Factory/GachaStatisticsExtension.cs#L42-L48)与鸿蒙的[GachaPeriodBrowser](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/components/GachaPeriodBrowser.ets#L84-L168)、[GachaHistoryService](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/service/GachaHistoryService.ets#L106-L191)对照。
  - 期次选择区只有日期和总抽数。补上五星与四星 UP 的图标和次数，组内按获得次数降序，同数保留原顺序。集录的大名单要限制首屏节点。
  - 验收时覆盖双角色池、武器池、集录、零获得和同次数，核对简中与英文、长名、读屏和窄窗横滑。

- [x] **02 · P1 · 祈愿历史只扫描一次**
  - Windows 的[按池归属](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/GachaLog/Factory/GachaStatisticsFactory.cs#L51-L82)、[分级计数](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/GachaLog/Factory/HistoryWishBuilder.cs#L60-L101)与鸿蒙的[GachaHistoryService](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/service/GachaHistoryService.ets#L109-L191)、[GachaPeriodBrowser](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/components/GachaPeriodBrowser.ets#L65-L71)对照。
  - 原实现为每期保存每一抽的引用，界面反复筛选和求和。按期次直接累计，按需准备选中期次的分组，及时停止过期工作。
  - 验收时检查原始 301 和 400、重叠边界、旧记录名称回退与空期次。抽数按记录计，洞察模式不保存明细。

- [x] **03 · P1 · 备齐勾选冲突恢复与局部更新**
  - Windows 的[勾选处理](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Cultivation/CultivationViewModel.cs#L282-L310)与鸿蒙的[CultivationRepo](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/data/repo/CultivationRepo.ets#L635-L650)、[CultivationViewModel](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/viewmodel/CultivationViewModel.ets#L773-L786)对照。
  - 原页失败只返回消息，成功会重读全项目、库存和元数据。区分冲突与一般错误，冲突后刷新，成功仅更新目标行和必要统计。
  - 验收时模拟 1,024 个目标、外部修改勾选、切项目和写入失败。记录额外数据库读取、图鉴读取与列表更新数量。

- [x] **04 · P1 · 区分库存、备齐和合成抵扣**
  - Windows 的[统计计算](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/Cultivation/CultivationService.cs#L125-L152)、[达标判定](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Cultivation/StatisticsCultivateItem.cs#L33-L47)、[统计行](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/CultivationPage.xaml#L496-L532)与鸿蒙的[CultivationPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/pages/CultivationPage.ets#L1006-L1025)、[ResinStatisticsService](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/service/ResinStatisticsService.ets#L202-L240)对照。
  - 总需求为 10、库存为 0 时，手动备齐或低阶合成可能让缺口显示 0。补上各自数量和实有达标状态，保留库存未知。
  - 验收时分别覆盖手动备齐、低阶三合一、库存未知、实有刚好达标及混合情况，不改库存和树脂公式。

- [x] **05 · P1 · 角色名片打开当前装备详情**
  - Windows 的[装备浮层](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/AvatarPropertyPage.xaml#L955-L1019)、[等级和精炼](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/AvatarInfo/Factory/SummaryAvatarFactory.cs#L110-L138)与鸿蒙的[CharacterNameCard](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/components/CharacterNameCard.ets#L174-L205)、[CharacterService](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/service/CharacterService.ets#L432-L456)对照。
  - 已有武器图、等级和精炼阶数，缺当前突破状态、主副属性及该精炼阶的效果。优先用已有详情，必要时从本地图鉴计算。
  - 验收时覆盖同一等级突破前后、精炼 1 和 5、缺少副属性、未知突破，以及切换快照后旧回调。

- [x] **06 · P1 · 背包搜索识别分类属性**
  - Windows 的[背包候选](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Backpack/BackpackFilterTokenBuilder.cs#L33-L85)、[输入提交](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/Control/AutoSuggestBox/AutoSuggestTokenBox.cs#L252-L266)与鸿蒙的[BackpackPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/pages/BackpackPage.ets#L507-L529)、[BackpackCatalog](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/model/BackpackCatalog.ets#L109-L118)对照。
  - 提交“已锁定”等文本原本只查名称。复用分类候选及稳定的属性编号，未命中仍按名称或实例标识查找。
  - 验收时对照同名装备的不同锁定状态、同类并集、跨类交集、输入法预编辑、切类后的旧候选和长 GUID。

- [x] **07 · P1 · 武器图鉴搜索识别品质、类型与副属性**
  - Windows 的[搜索词](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/Control/AutoSuggestBox/SearchTokens.cs#L57-L65)、[武器筛选](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Wiki/WeaponFilter.cs#L30-L67)与鸿蒙的[WikiWeaponPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/pages/WikiWeaponPage.ets#L341-L352)、[WikiWeaponPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/pages/WikiWeaponPage.ets#L437-L460)对照。
  - 提交始终生成名称条件。让明确匹配的本地化属性与筛选菜单共享编号和五项上限，保留原名与 ID 搜索。
  - 验收时用“五星”“长柄武器”找到护摩之杖，切换英文后编号不变。同名物品不合并。

- [x] **08 · P1 · 从图鉴目录直接规划指定目标**
  - Windows 的[角色菜单](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/WikiAvatarPage.xaml#L190-L197)、[武器菜单](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/WikiWeaponPage.xaml#L167-L174)与鸿蒙的[WikiCatalogCells](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/components/WikiCatalogCells.ets#L63-L133)、[CultivationDraftViewModel](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/viewmodel/CultivationDraftViewModel.ets#L239-L247)对照。
  - 当前只能从详情加入。给角色和武器列表、网格添加右键或长按入口，按触发条目的 ID 打开离线草稿。
  - 验收时选中甲，长按乙，草稿只显示乙。取消后保留原选择和筛选，回收后的旧菜单不能操作新行。

- [ ] **09 · P1 · 角色技能与命座的术语解释**
  - Windows 的[链接上下文](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Wiki/LinkMetadataContext.cs#L23-L54)、[说明文本](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/Control/TextBlock/DescriptionTextBlock.cs#L259-L308)与鸿蒙的[WikiMetaService](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/service/WikiMetaService.ets#L429-L477)、[WikiAvatarConstellations](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/components/WikiAvatarConstellations.ets#L68-L75)对照。
  - 原页面清洗富文本时移除了交互。优先解析当前角色技能链接，词条链接另核对本地数据覆盖。未识别项保留可读文本。
  - 验收时用爱可菲的 S11122、S11125 核对对应技能，检查未知标签、循环引用、切角色和切语言，不提前加载全部技能。

## P2 浏览、输入与视觉一致性

- [x] **10 · P2 · 首次新建与空项目分开引导**
  - Windows 的[两类空态](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/CultivationPage.xaml#L602-L742)与鸿蒙的[CultivationPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/pages/CultivationPage.ets#L1335-L1377)对照。
  - 没有项目和已有空项目使用同一组提示。分别展示创建首个项目与从图鉴或角色添加目标的入口。
  - 验收时核对读取中、失败重试、没有项目、空项目、筛选无匹配五种状态。

- [x] **11 · P2 · 养成搜索增加结构化建议**
  - Windows 的[建议及筛选词](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/CultivationPage.xaml#L747-L764)、[结构化条件](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/Control/AutoSuggestBox/SearchTokens.cs#L19-L32)与鸿蒙的[CultivationPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/pages/CultivationPage.ets#L1166-L1276)对照。
  - 名称和分类菜单彼此分离。输入时提供元素、武器类型、品质和目标类别建议，主动点选后转换。
  - 验收时确认自由文本仍能提交，建议不逐条扫描项目，切换语言后保留条件，组合输入和五项上限有效。

- [x] **12 · P2 · 角色网格显示养成摘要**
  - Windows 的[网格模板](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/AvatarPropertyPage.xaml#L113-L235)与鸿蒙的[CharacterPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/pages/CharacterPage.ets#L774-L794)、[CharacterPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/pages/CharacterPage.ets#L364-L425)对照。
  - 头像、名称和等级不足以比较培养进度。补好感、命座、武器和战斗天赋，按内容宽度取舍，从已加载的快照或分批详情生成。
  - 验收时验证同 ID 的迟到详情、旅行者、未知命座、同等级换武器与视图切换。切换布局不触发详情请求。

- [x] **13 · P2 · 背包按分类保留排序及初始方向**
  - Windows 的[排序令牌](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Backpack/BackpackViewModel.cs#L423-L428)、[初始方向](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/Control/AutoSortBox/AutoSortToken.cs#L24-L31)与鸿蒙的[BackpackPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/pages/BackpackPage.ets#L434-L456)对照。
  - 切分类会丢排序，名称与套装初始方向不同。按当前档案和分类保存顺序及方向，切档和还原时丢弃旧状态。
  - 验收时用评分降序加等级升序往返两种分类，清除筛选不改变排序，切档不继承。

- [x] **14 · P2 · 圣遗物评分与强化次数视觉提示**
  - Windows 的[角色分色](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/AvatarPropertyPage.xaml#L37-L68)、[背包分色](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/BackpackPage.xaml#L31-L65)与鸿蒙的[CharacterNameCard](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/components/CharacterNameCard.ets#L155-L162)、[BackpackPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/pages/BackpackPage.ets#L1030-L1041)对照。
  - 分值和强化次数缺少可比较的颜色提示。依据上游刻度映射主题资源，保留数字与可访问名称。评分系数已核对，不修改公式。
  - 验收时覆盖零分、单件和总分边界、未激活属性、未知值、切换方案、深浅色和明亮壁纸。

- [x] **15 · P2 · 周历直达养成与无生日提示**
  - Windows 的[首页日历](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Card/CalendarCard.xaml#L114-L126)、[导航目标](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Calendar/CalendarViewModel.cs#L29)与鸿蒙的[HomeCalendarCard](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/components/HomeCalendarCard.ets#L249-L282)、[CalendarPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/pages/CalendarPage.ets#L590-L595)对照。
  - 保留当前活动日历入口。增加养成项目导航，在没有生日时显示明确提示。
  - 验收时覆盖无项目、已选项目、无生日、多生日和周日全开。点击材料或角色仍打开各自资料。

- [x] **16 · P2 · 筛选词键盘选择和删除**
  - Windows 的[键盘操作](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/Control/AutoSuggestBox/AutoSuggestTokenBoxItem.cs#L301-L383)与鸿蒙的[WikiNameBar](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/components/WikiNameBar.ets#L19-L30)、[WikiAvatarPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/pages/WikiAvatarPage.ets#L841-L870)对照。
  - 已有查找和 Esc，补空输入退格选中上一词、左右移动和删除。手机保留点击移除。
  - 验收时验证五个筛选词、中文组合输入、文本选区和同名怪物。每次删除只更新一次。

- [x] **17 · P2 · 成就行上下文菜单与版本复制**
  - Windows 的[右键与文本选择](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/AchievementPage.xaml#L124-L197)与鸿蒙的[AchievementPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/1414d1eec55ce730b04903588c94ef11d151df87/entry/src/main/ets/pages/AchievementPage.ets#L1087-L1136)对照。
  - 保留手机更多菜单，桌面整行支持右键，版本号允许本机复制。
  - 验收时确认复制不切换勾选或写库，切档和列表复用后旧动作不会指向新成就。

## 验收记录

- [基线 CI 49723970850](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49723970850) 通过 104 套主机回归、API 26 构建和原生检查。未签名 HAP 为 96,818,010 字节，原生检查 0 错误、16 条性能警告。
- [第 01、02、03、04、05、07 项 · d1fe90c](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49725839544) 104 套主机回归通过。32,768 条重复祈愿只查找 32,768 次，得到 1 项计数，期间检查有效性 18 次。1,024 个养成目标中两次勾选用了 6 次查询，只通知 2 行变化。角色面板核对了突破前后和精炼 1、5，武器搜索以中英文及随包数据核对。
- [第 08、10、11、13 项 · ad7adbc](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49726607761) 104 套主机回归通过。验证了图鉴选中项与草稿目标独立，养成首次引导只在读取成功且无项目时出现，结构化建议与自由文本共用上限，背包排序在分类间往返保留。
- [第 12、15 项 · c59622a](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49727313948) 104 组回归通过。角色网格复用已有等级与天赋摘要，检查单行更新和失效。周历分别验证养成、活动和无生日状态。
- [第 06、14、16、17 项 · 34a0ce4](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49728657762) 105 套回归通过。补查背包中英文条件、五项上限、水平滚动边缘材质、评分中点取偶、未激活属性和主题。三个图鉴检查键盘、输入法与过期选择，成就菜单检查跨档保护。色标用鸿蒙原生叠色，中间色舍入与实机观感待比对。
- 下一次设备验证按[离线复测清单](TESTING.md#2026-12-16-离线移植验证)执行。真机未连接期间只记录源码和 CI 证据。
