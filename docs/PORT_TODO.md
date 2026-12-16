# Windows 源码差距与移植 TODO

## 当前待办与设备复测

第 93–109 项已在 `dev` 通过[代码回归与构建](TESTING.md#档案恢复与离线体验)。第 110–111 项留给下一轮。勾选只表示列出的代码行为已检查，真机结果单独记录。

### 下一轮源码复核

| 状态 | 已确认的差距 | 完成标准 |
| --- | --- | --- |
| [ ] 110 · 剧诗辉彩祝福 | Windows [独立显示等级和说明](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/RoleCombatPage.xaml#L147-L168)。鸿蒙[缺图或导入档案](../entry/src/main/ets/pages/RoleCombatPage.ets)会漏掉等级，[解析](../entry/src/main/ets/model/RoleCombat.ets)在没有等级效果时还可能覆盖原说明 | 无图、离线导入和正常图标都能看到相同等级。等级效果保留分段，空效果使用已有说明，离线导入不请求原链接 |
| [ ] 111 · 评分跨窗口同步 | Windows [按当前配置重算评分](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Backpack/BackpackViewModel.cs#L312-L324)，[角色有各自的选择](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/AvatarProperty/AvatarPropertyViewModel.cs#L309-L346)。鸿蒙背包和角色页已监听评分变化，[本地保存](../entry/src/main/ets/service/BackpackScoreService.ets)却没有通知另一窗口 | 修改、删除或切换评分方案后，另一窗口显示和导出的分数一致。取消与失败不触发重算。核对切角色后打开的旧菜单不会误选新方案 |

### API 26 真机复测

用独立测试档案和同一提交的包。记录提交号、设备、语言、窗口尺寸和观察结果。优先复测新增的第 11–14 组，再按受影响的模块选择前十组。

| 状态 | 操作 | 通过条件 |
| --- | --- | --- |
| [ ] 设备 1 | 在手机窄窗和横屏平板切换中英文与大字号 | 账号洞察折线能重绘，展开明细可读。武器效果、装扮名、周历计划筛选不被遮挡，按钮中心能点中 |
| [ ] 设备 2 | 用合成 UIAF 从其他应用打开成就导入链接，分别冷启动和热启动 | 只打开本窗口的粘贴按钮。取消不读剪贴板，手动粘贴后出现预览，重复唤起不叠加页面 |
| [ ] 设备 3 | 用测试档案在两窗口切档、还原同编号备份、并发改库存 | 旧成就菜单、复制请求、库存编辑和图表快照失效。另一窗口的新记录不被覆盖 |
| [ ] 设备 4 | 在三个周期页和大祈愿档案中快速滚动、切期和切到后台 | 日期、成绩、徽标和选中项同步。检查实际预加载量、帧耗时和内存，不用主机计数推算设备帧率 |
| [ ] 设备 5 | 用测试数据库副本从首次设置打开导入，跨 720 和 840 vp 拖动窗口。在低高度横屏中调出设置编辑键盘 | 系统选文件后能返回预览，旋转不丢勾选和进度。主动退出后旧按钮失效。设置面板可滚动到保存与取消 |
| [ ] 设备 6 | 用触控、鼠标和读屏快速滚动公告、换分类，再长按祈愿列表与网格中的物品 | 公告跳转和倒计时对应当前卡片，双击不开两页。长按和读屏结果一致，缺图时能辨认首字，未知记录不标成非 UP |
| [ ] 设备 7 | 从系统添加五款卡片的 2×2 和 2×4 实例，缩放、虚化、换图、开关昵称与多角色，重启桌面后再检查 | 便笺数字和委托奖励清晰，翻页不打开应用。装饰卡只更新所选实例，时钟和生日显示合理，切号不留旧信息 |
| [ ] 设备 8 | 正常网络下检查祈愿换页、弹窗居中和图标加载，再用测试档案中断后重试 | 正常页最多 20 项，颂愿最多 5 项。内容滚动不挤掉取消按钮。中断未完成的池不产生遗漏，双窗取消互不影响 |
| [ ] 设备 9 | 先正常查看各模块，再断网切换便笺、角色、战绩、祈愿、公告、札记和日历，随后退出账号 | 已有内容保持可读，空结果能重试。登录信息不可用时不串数据。进程重启后不要求只存在内存中的内容仍可读 |
| [ ] 设备 10 | 横竖切换、滑动手机页签、拖动卡片、快速重复选择侧栏及打开刷新窗口 | 当前页和高亮一致，滚动时卡片及时恢复，窗口不重复入栈。检查开启减少动态效果后的交互 |
| [ ] 设备 11 | 640×300 vp 窗口展开成就筛选并唤起键盘。导入较大的合成 UIAF，分别在写入中取消和等待完成 | 工具区与结果均可操作。取消后旧档案完整，最终保存期间不重复提交，读取失败可在原页重试 |
| [ ] 设备 12 | 两个窗口分别选档、切换账号和还原测试备份。在祈愿页签与独立入口搜索 UP 历史，切换简中和英文，连续点开图鉴 | 旧菜单不能改动新档案。窄屏返回保留搜索和列表位置，双栏不拦截外层返回。打开图鉴只跳一次 |
| [ ] 设备 13 | 同步角色与装备后断网重进养成，增减经验书库存，切换「只看缺少」。在 839 与 840 vp 间切换图鉴、快速换角色 | 资料完整才带入进度。四本蓝书可抵一本紫书，三本时仍缺 5,000 经验。图鉴无串图，深浅主题的技能文字和术语可读 |
| [ ] 设备 14 | 从旧版覆盖升级，摆放多张便笺卡，测试角色缺少昵称、关闭昵称、停止追踪和多角色部分刷新失败 | 旧账号名不会被当作游戏昵称。缺名显示标题或序号，各实例只显示允许的角色。核对系统后台调度和桌面刷新时机 |

## 已通过 CI 的源码对照

| 批次 | 对照重点 |
| --- | --- |
| 93–109 | [成就](#成就档案与导入)、[离线养成和档案](#离线养成图鉴和祈愿档案)、[阅读与窗口](#阅读体验与短窗口)、[材料折算](#养成材料折算)、[多角色便笺](#多角色便笺刷新)、[隐藏页](#养成页面可见性) |
| 74–92 | [桌面卡片与离线体验](#桌面卡片与离线体验)、[祈愿拉取](WISH_REFRESH.md)、[动效](MOTION.md) |
| 72–73 | [公告和祈愿卡片](#公告与祈愿卡片) |
| 66–71 | [跨窗口库存、窄屏编辑与导入](#跨窗口与窄屏复查) |
| 61–65 | [组合筛选、历史选期和跨档操作](#组合筛选与跨档操作) |
| 58–60 | [洞察刷新和长列表](#洞察刷新与长列表)、[成就导入链接](#应用入口) |
| 50–57 | [成就搜索、祈愿历史和周期挑战](#成就祈愿与挑战) |
| 41–49 | [洞察图表、图鉴、养成与周历](#洞察图鉴与养成) |
| 1–40 | [以往差距与复测记录](#已完成批次) |

## 成就档案与导入

对照 [鸿蒙 d522626](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/tree/d5226269bc88830723890928addff3b197d409a7) 与 Windows `ae39e13cf`。表中差距描述改动前的行为，验收对应[本轮合成用例](TESTING.md#档案恢复与离线体验)。

| 状态 | 改动前的差距 | 验收条件 |
| --- | --- | --- |
| [x] 93 · P0 成就读取失败 | Windows [区分初始化和空档案](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/AchievementPage.xaml#L249-L253)，[核对档案后发布列表](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Achievement/AchievementViewModel.cs#L294-L335)。鸿蒙 `AchievementPage` 先更换档案再取记录，读取失败可能误显示新建入口或无结果，工具栏也不能用 | 分别模拟档案列表、记录和分类读取失败，可在原页重试。只允许本次还原后同一档案的有效快照只读展示，切档、还原和迟到结果不能串档 |
| [x] 94 · P1 成就分类定位 | Windows [选中分类随列表定位](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/AchievementPage.xaml#L435-L445)。鸿蒙同时用关键词和未完成筛选时，勾完末项会让仍在生效的分类从列表消失 | 保留详情选中项和零命中状态，回宫格后只显示真实匹配。排序、切换每日委托与窄宽窗保留明确的选择，无关勾选不抢滚动 |
| [x] 95 · P1 UIAF 写入 | Windows [单独显示导入进度](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Achievement/AchievementImporter.cs#L108-L119)并[切到后台合并](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/Achievement/AchievementService.cs#L116-L149)。鸿蒙的预览已分批，确认后仍在同一个同步事务读写整档 | 改成单事务异步分批写入。进度可见，提交前取消、写入失败或目标失效不留半档。至少 2,049 条记录覆盖三种策略、重复行、冲突和一次提交 |

## 离线养成、图鉴和祈愿档案

| 状态 | 改动前的差距 | 验收条件 |
| --- | --- | --- |
| [x] 96 · P1 养成候选 | Windows [默认从本地读取角色](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/AvatarInfo/AvatarInfoService.cs#L25-L40)。鸿蒙 `CultivationViewModel.load` 有 UID 时只走网络，新开页面断网后候选为空 | 先读与当前账号、UID 匹配的名单，保留合法空名单。刷新失败可以继续选择，切号和迟到结果不串数据 |
| [x] 97 · P1 养成草稿 | Windows [用已选择的角色批量生成草稿](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/AvatarProperty/AvatarPropertyViewModel.cs#L610-L647)。鸿蒙勾选后重新请求名单和详情 | 已有完整本地资料时，角色和装备均可离线生成可核对的草稿。换装备、缺详情或突破未知时不虚构进度，切换计划不能写错目标 |
| [x] 98 · P1 图鉴详情按需加载 | Windows [武器详情跟随选择](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/WikiWeaponPage.xaml#L278-L305)，[未挂载的图片取消请求](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/Control/Image/CachedImage.cs#L106-L151)。鸿蒙窄屏筛选会给隐藏的详情计算曲线并加载大图 | 手机目录筛选不读隐藏的技能、名片、曲线和原图。打开角色、武器或怪物时再加载，跨 840 vp 切换不丢选中项，同帧选择只启动最后一次详情读取，迟到图像不覆盖新条目 |
| [x] 99 · P0 祈愿选档与菜单 | Windows [选项绑定档案对象](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/GachaLogPage.xaml#L388-L394)。鸿蒙原生下拉回调按最新数组解释旧下标，菜单还会对后来选中的档案执行操作 | 列表重排、删档、窗口还原同编号档案后，旧选项及菜单失效。当前选项仍可用，不能出现对另一档的删除确认或导出 |
| [x] 100 · P0 祈愿档案一致性 | Windows [按档案标识查询](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/GachaLog/GachaLogRepository.cs#L22-L34)并[成功后发布统计](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/GachaLog/GachaLogViewModel.cs#L421-L450)。鸿蒙读取统计和明细只传自增编号，切档失败可能显示空结果，删档成功后重读失败可能保留旧数据 | 切档、删除和还原中核对 UID 与数据库代次。读错档或加载失败显示可重试状态，不把错误记成零抽。新提交不可因页面刷新失败而重复执行 |

第 99 项已通过 [dev 的 c78edad](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49815244979)。

## 阅读体验与短窗口

| 状态 | 改动前的差距 | 验收条件 |
| --- | --- | --- |
| [x] 101 · P1 角色技能说明 | Windows [技能段落](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/WikiAvatarPage.xaml#L63-L90)通过[富文本控件保留强调和元素色](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/Control/TextBlock/DescriptionTextBlock.cs#L129-L185)。鸿蒙 `WikiTermViewModel` 清掉术语链接外的格式 | 普通攻击、重击等分节容易分辨，元素标注在深浅色均可读。术语仍能打开，嵌套、缺标签及未知颜色保持可读，英文单词间隔不丢失 |
| [x] 102 · P1 祈愿 UP 历史 | Windows [物品卡片突出倒计时和期次](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Specialized/CountdownCard.xaml#L63-L104)。鸿蒙头部常驻元数据计数和无效项，英文模式下搜索、倒计时与详情仍出现硬编码中文 | 去掉诊断栏，列表优先显示物品、间隔和最近期次。简中英文覆盖搜索、读屏、日期、期次、重试和空状态。多池同一期仅计一次，进行中与结束不足一天可分辨 |
| [x] 103 · P1 UP 历史保留 | Windows [离线生成已开始期次](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/GachaLog/GachaLogWishCountdownService.cs#L24-L48)。鸿蒙 `WishHistoryViewModel.load` 读失败会清掉仍有用的内容 | 暂时失败保留当前有效资料、筛选和详情，不伪造新期次。未加载成功时清楚提示可重试。跨开池时间、切语言、切后台不空转，成功空结果不沿用旧内容 |
| [x] 104 · P1 UP 详情返回 | Windows [在卡片中打开历史](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Specialized/CountdownCard.xaml#L107-L151)仍能看到原列表。鸿蒙窄屏详情按系统返回会离开整页，旧图鉴跳转可能重复触发 | 从祈愿页签或独立入口进入，窄屏返回只收详情并保留搜索和列表位置。宽屏不吞外层返回，重复打开图鉴只跳一次，隐藏页和旧条目不触发跳转 |
| [x] 105 · P1 成就短窗口 | Windows [命令栏收纳筛选和档案操作](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/AchievementPage.xaml#L295-L415)。鸿蒙窄窗展开筛选、新建或粘贴时会挤掉列表 | 640×300 vp 与键盘缩高后可访问操作和结果，跨 840 vp 不清空输入，粘贴保持系统按钮，Escape 与返回逐层收起 |

## 养成材料折算

| 状态 | 改动前的差距 | 验收条件 |
| --- | --- | --- |
| [x] 106 · P1 经验书缺口 | Windows [加入低阶书库存](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/Cultivation/CultivationService.cs#L304-L315)并[按实际经验折抵](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/Cultivation/CultivationResinStatisticsService.cs#L43-L60)。鸿蒙树脂会折算经验，材料列表只扣同种书。需要一本紫书且有四本蓝书时，两边提示相反 | 实物库存保持不变，列表、缺口排序、只看缺少和启示之花使用同一份折算。覆盖三、四、五本蓝书，绿蓝混用、直接消耗、手动备齐和跨窗口变更。经验折抵不标成合成 |

## 多角色便笺刷新

| 状态 | 改动前的差距 | 验收条件 |
| --- | --- | --- |
| [x] 107 · P1 桌面更新次数 | Windows [逐角色处理后只刷新一次磁贴](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/DailyNote/DailyNoteService.cs#L163-L204)。鸿蒙 `DailyNoteService` 每完成一人就更新所有卡片，并触发各页重读整份名单 | 五位成功、一位失败、三个实例时，每位成功角色保留独立快照和通知，每张卡片只推一次，首页和便笺页各至多重读一次。没有成功结果不重复推送，切号、任务中止或取消跟踪后不泄露旧角色。单人刷新仍及时生效 |
| [x] 108 · P0 卡片昵称 | Windows [只取游戏角色昵称](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/DailyNote/DailyNoteTileContentFactory.cs#L253-L257)，缺失时回退 UID。鸿蒙在昵称缺失时可能显示旧快照中的账号名称 | 鸿蒙只显示已核实的当前游戏昵称。缺名、数字标识、停用昵称时使用标题或角色序号。覆盖旧数据、换名、同设备多账号和开关切换，禁止把账号名传给桌面 |

## 养成页面可见性

| 状态 | 改动前的差距 | 验收条件 |
| --- | --- | --- |
| [x] 109 · P1 隐藏页换账号 | Windows [按需取角色数据](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/AvatarInfo/AvatarInfoService.cs#L25-L40)。鸿蒙库存和计划已有可见性检查，`CultivationPage.accountChanged` 却能在页面隐藏时启动角色和计划读取 | 隐藏时立即清掉上个账号的列表与草稿，连续通知只合并成一次待处理操作。返回前台只读最新账号，不重复读取计划或材料，退出页面不留回调 |

## 桌面卡片与离线体验

原型参照 Windows [单角色磁贴](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/DailyNote/DailyNoteTileContentFactory.cs#L90-L119)与[多角色磁贴](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/DailyNote/DailyNoteTileContentFactory.cs#L219-L256)。沿用鸿蒙 Form 的两种现有尺寸。先核对数据，再验交互和视觉。

| 进度 | 差距和验收 |
| --- | --- |
| [x] 74 · 委托与时效 | 区分是否完成、奖励是否明确领取、计数不全、跨日重置和过期快照。兼容旧数据，周一后不沿用上周次数 |
| [x] 75 · 内容自选 | 在「实时便笺」的卡片设置选择两项辅助信息、隐藏昵称和附加角色。保留原背景、添加入口与保存失败重试 |
| [x] 76 · 安全更新 | 未知尺寸优先核实，无法确认时只推小卡。清空或隐藏后合并式宿主不得残留其他角色数据。覆盖系统延迟返回 |
| [x] 77 · 进入便笺 | 点卡片主体仅打开本窗口的便笺页，不传 UID。刷新和翻页独立，不触发跳转。核对冷启动、切回应用和重复点击 |
| [x] 78 · 版面 | 树脂读数、回满提示与委托状态优先，多角色宽卡分页。长姓名、未知数值、无快照、明暗名片、读屏、更新失败均能辨认 |
| [x] 79 · 隐私与边界 | 只在用户刷新时发出刷新请求。卡片不展示原始服务错误或账号标识。模拟重建、尺寸切换与手动刷新并发 |

[实时便笺的首版改进](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49799927034)通过 115 套主机回归、仓库检查、原生 Lint 和 HAP 构建。装饰卡片、背景调节和委托状态说明见[桌面卡片](DESKTOP_WIDGETS.md)。

| 进度 | 后续验收 |
| --- | --- |
| [x] 80 · 装饰卡服务 | 每张卡独立选择角色，删除重加不能沿用旧编辑器。生日、闰日和每日轮换有固定样本，扩展不读取账号 |
| [x] 81 · 卡片中心 | 在两种窗口布局预览、添加和编辑同款多张卡片。网络不可用时仍有随包图片，列表刷新失败时保留草稿 |
| [x] 82 · 四种卡面 | 纯名片无文字或按钮。角色留影、时钟、生日都能独立切换，点击卡片只进入装饰设置 |
| [x] 83 · 背景滑杆 | 便笺默认插画，自选背景显露程度、缩放与虚化。只模糊图像，确保两套主题可读，去掉常驻刷新时间 |
| [x] 84 · 便笺离线 | 保留身份核对通过的本地便笺。断网时可看，明确退出或切号后不泄露旧内容 |
| [x] 85 · 角色离线 | 当前角色的本地详情仍可用时补足受损列表，保留合法空名单与主动删除语义 |
| [x] 86 · 祈愿抓取 | 对照 Windows 窗口和分页实现。居中展示当前角色或武器图标，核对重复、失败、重试、换档和离线历史 |
| [x] 87 · 界面动效 | [导航和按压](MOTION.md)区分手机页签与宽屏编号。核对连续切页、拖动取消按压、隐藏页面不响应和减少动态效果 |
| [x] 88 · 战绩回看 | [周期挑战](CHALLENGE_PERIODS.md)在线更新失败后仍能打开有归属的本地记录。新选期不接受旧错误消息 |
| [x] 89 · 公告缓存 | [公告阅读](REGIONAL_LEDGER_ANNOUNCEMENTS_2026-10-05.md)在刷新失败时返回匹配当前列表的旧内容，区分过期与已撤下 |
| [x] 90 · 札记和活动 | 会话内离线切换已读月份或重新进入活动，核对换号、跨年、跨日与空列表 |
| [x] 91 · 祈愿读取性能 | 对照 Windows 的[增量边界](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/GachaLog/GachaLogFetchContext.cs#L51-L66)，[刷新](WISH_REFRESH.md)中合并一次多池读取，不排序且能中止。核对旧重复项与 64 位编号 |
| [x] 92 · 便笺日期与提醒 | [页面和桌面](DESKTOP_WIDGETS.md#跨日时的变化)共用国服 04:00 边界。缺失领奖标记时不催领。仅周一重置折扣，不发额外请求 |

[桌面卡片](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49803064621)已通过 118 套回归。[断网和导航](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49805478463)已通过 119 套回归。[居中祈愿窗口与公告](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49807764667)已通过 120 套回归。三次均完成仓库检查、原生 Lint 和 HAP 构建。

[札记和日历](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49808311136)与[祈愿查询优化](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49809198441)通过后，[dev 的 5731d80](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49810548142) 继续验证了便笺重置与提醒条件。完整结果见[测试说明](TESTING.md#桌面卡片离线查看与祈愿拉取)。

## 公告与祈愿卡片

- [x] **72 · 公告卡片绑定**。对照 [点击进入本条公告](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/AnnouncementPage.xaml#L142-L148)。公告页和首页复用卡片时，旧点击、悬停、可见范围事件不影响新记录。连续点击只打开一次，分类切换后忽略旧的失败提示。首次导入盖住首页时暂停计时。
- [x] **73 · 祈愿摘要读屏与缺图**。对照 [保底和 UP 标记](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Specialized/StatisticsCard.xaml#L80-L119)。列表和网格的读屏与长按提示区分保底、UP、明确非 UP 和未知。图片尚未就绪或解码失败时能辨认对应物品，复用后不残留旧图。

72–73 由 [dev 的 76026db](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49795561970) 通过 112 套主机回归、仓库检查、原生 Lint 和 HAP 构建。见[公告交互回归](../tests/announcement-countdown.cjs)和[祈愿摘要说明](WISH_HISTORY_OFFLINE_2026-10-05.md#祈愿总览的结果提示)。

## 跨窗口与窄屏复查

- [x] **66 · 库存独立刷新**。对照 Windows [保存单项后重算](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Cultivation/CultivationViewModel.cs#L314-L322)和[背包导入后刷新](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Cultivation/CultivationViewModel.cs#L407-L414)。两个窗口打开同一项目，核对数量、合成和树脂。库存更新不重读周历和全部目标，不影响其他项目。取消、回滚不通知，旧查询不能吞掉较晚提交。
- [x] **67 · 预览图先失败**。[图标组件](../entry/src/main/ets/components/MetaIcon.ets)先显示随包预览，再异步请求原图。模拟预览解码失败后已下载原图仍成功显示。换图、缩小、回收或清缓存后不得发布旧结果。
- [x] **68 · 设置编辑按钮可达**。[设置页](../entry/src/main/ets/pages/SettingPage.ets)在横屏小窗和键盘弹出时仍能滚动到保存、取消。宽窄切换保留输入，返回先退出编辑，取消不提交。
- [x] **69 · 首次导入跨布局**。[首页](../entry/src/main/ets/pages/Index.ets)在 720 vp 两侧切换时，已选的 Windows 数据库副本、预览和档案勾选应保留。主动离开首页或切换账号后让旧操作失效。
- [x] **70 · 期次列表复用**。[复用单元](../entry/src/main/ets/components/ChallengePeriodRail.ets)共用列表回调，回收时清理旧绑定。检查同编号替换、日期只为可见行生成、切换时仅两项收到通知，以及原生 Lint。
- [x] **71 · 库存编辑冲突反馈**。[养成库存](CHARACTER_AND_INVENTORY.md#两个窗口同时修改库存)显示另一窗口更新后未保存的输入值，重新选择材料时清空旧提示。中英文核对同步结果中的项目和种类数、空项目入口及保存提示。

66–68 与 70 已通过 [dev 的 737867e](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49793400796)。69 与 71 在 [dev 的 2fff303](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49794146563) 一并通过 112 套主机回归、仓库检查、原生 Lint 和 HAP 构建。库存查询次数和首次导入复测范围见[验证说明](TESTING.md#开发分支打包与性能复查)。

## 组合筛选与跨档操作

| 进度 | Windows 参考 | 鸿蒙差距与验收 |
| --- | --- | --- |
| [x] 61 · 连续输入筛选词 | [图鉴词表](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/Control/AutoSuggestBox/SearchTokens.cs#L44)、[按角色筛选](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Wiki/AvatarFilter.cs#L69) | 英文搜索不能把完整角色名或星级拆成多个任一匹配的词。核对同姓角色、多个条件粘贴、输入法预编辑、退格和数量上限 |
| [x] 62 · 自动选期 | [深渊](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/SpiralAbyss/SpiralAbyssViewModel.cs#L125)、[剧诗](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/RoleCombat/RoleCombatViewModel.cs#L142)、[幽境](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/HardChallenge/HardChallengeViewModel.cs#L158) | 初始化或主动刷新后从合并的有效战绩选择最近一期，避免稀疏响应覆盖较新的本地记录。无战绩时只预览当前开放期，不自动选中未来期 |
| [x] 63 · 幽境切换模式 | [有效模式](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/HardChallenge/HardChallengeView.cs#L25-L38)、[选中项](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/HardChallengePage.xaml#L169-L187) | 同一时刻的期次、难度、耀金角色、队伍应属于同一记录。从单人切至仅有联机的期次后，旧点击不能切回空白面板 |
| [x] 64 · 背包与养成联动 | [按背包同步库存](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Cultivation/CultivationViewModel.cs#L385-L414) | 同步提交后其他窗口刷新库存、缺口、合成和树脂。背包页跟随项目增删，保持筛选，保存前核对预览。失败、取消时不通知 |
| [x] 65 · 期次页面操作 | [工具栏和期次列表](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/HardChallengePage.xaml#L130-L161) | 窄屏菜单打开后切换档案、期次或离开页面，旧的刷新、统计、洞察及归档选择操作失效。列表复用同编号时旧点击不能选中新记录。中英文下核对菜单与返回按钮的读屏名称 |

61–65 由 [dev 的 7ac1300](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49791406899) 通过 112 套主机回归、仓库检查、原生 Lint 和 HAP 构建。使用步骤与边界见[组合筛选](WIKI_DETAILS.md#角色资料的组合筛选)、[选期](CHALLENGE_PERIODS.md#选中期次)和[背包同步](CHARACTER_AND_INVENTORY.md#从背包同步项目库存)。

## 洞察、图鉴与养成

以下按 [Windows ae39e13cf](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/tree/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb) 与[鸿蒙 5926a24](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/tree/5926a24cffd772024c0507351f8e911a0c511582) 对照。每项给出参考实现、需要补齐的行为和验收条件。进度在 [dev 的这张表](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/dev/docs/PORT_TODO.md) 更新。打勾表示代码和 CI 验证完成，真机验收另记。

| 进度 | Windows 依据 | 鸿蒙差距与验收 |
| --- | --- | --- |
| [x] 41 · 剧诗历史 | [CreateSeries](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/AccountInsights/AccountInsightsHistoryService.cs) | `AccountInsightsService` 先限行会让坏记录挤掉有效期次。倒序读取到 12 个有效勋章点，跳过缺失、错期和异常，保留真实零分 |
| [x] 42 · 祈愿分池 | [GachaConfigTypeExtension](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Web/Hoyolab/Hk4e/Event/GachaInfo/GachaConfigTypeExtension.cs) | 洞察图使用统一查询池，合并双角色池和颂愿子池，等量分组不重键。保留原始记录与导出值 |
| [x] 43 · 洞察图表 | [CreateChart](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Window/AccountInsightsWindow.Charts.cs) | 时序展示趋势、均值、最新和变化，分类展示总计与实际比例。覆盖单点、零值、下降及同长度替换 |
| [x] 44 · 角色装扮 | [CostumeTemplate](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/WikiAvatarPage.xaml) | 只有默认装扮的角色也能读到装扮原名与描述。切换角色、服装、语言和缺图时核对同一条目 |
| [x] 45 · 图鉴格式 | [DescriptionTextBlock](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/Control/TextBlock/DescriptionTextBlock.cs) | 武器精炼的指定数值和怪物说明中的斜体保留强调。区分常量和随精炼变化的数值，异常标记安全降级 |
| [x] 46 · 装备导出 | [CreateWeapon](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/AvatarInfo/Factory/SummaryAvatarFactory.cs) | 角色文本导出与装备面板采用相同曲线和突破阶段，优先原值。单人、筛选批量和突破未知时都不修改快照 |
| [x] 47 · 库存更新 | [CultivationViewModel](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Cultivation/CultivationViewModel.cs) | 单项库存保存后核对缺口、合成和树脂，避免重读全部目标，切项目或还原时禁止旧界面继续写入 |
| [x] 48 · 手动精炼 | [BackpackWeaponItemView](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Backpack/BackpackWeaponItemView.cs) | `UIIFCodec.manual` 缺词条 ID 时丢弃精炼。区分未知和一阶，支持一至五阶展示与往返，拒绝越界且不伪造词条 |
| [x] 49 · 周历材料 | [CalendarCard](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Card/CalendarCard.xaml) | 首页和日历弹层区分天赋书与武器突破材料，展示计划命中对象。统一中英文提示，切日、切计划或隐藏后不接受旧入口跳转 |

41–49 已由 [dev 的 f6e5770](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49782467156) 通过 109 套主机回归、隐私检查、原生 Lint 和 API 26 HAP 构建。设备尚未复测。使用与边界见[账号洞察](INSIGHTS_CHARTS.md)、[图鉴](WIKI_DETAILS.md)、[角色和库存](CHARACTER_AND_INVENTORY.md)、[精炼](DATA_AND_INTERCHANGE.md#手动录入武器精炼)和[周历](ARCHITECTURE.md#材料周历)。

## 成就、祈愿与挑战

| 进度 | 对照源码 | 验收条件 |
| --- | --- | --- |
| [x] 50 · 成就搜索下钻 | [成就视图](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/AchievementPage.xaml) | 在宫格按编号、版本、标题或描述筛选。点分类后保留筛选，按一次返回到原宫格，再按一次清空搜索 |
| [x] 51 · 成就档案归属 | [档案选择绑定](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/AchievementPage.xaml) | 档案重排、跨窗口删除或同编号还原后，旧菜单和选择事件不能写入、导出或删除其他档案 |
| [x] 52 · 期次获得物徽标 | [HistoryWishGridTemplate](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/GachaLogPage.xaml) | 已获得的角色显示元素，武器显示类型，未知项不臆测。复核重复记录只按不同物品取标，读屏保留名称与数量 |
| [x] 53 · 第二角色池 | [祈愿期次匹配](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/GachaLog/Factory/GachaStatisticsFactory.cs) | 单条记录显示原始 400 对应的第二池，总览、保底仍与 301 合并，导出保持原来池号 |
| [x] 54 · 挑战发布区间 | [深渊](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/SpiralAbyss/SpiralAbyssView.cs)、[剧诗](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/RoleCombat/RoleCombatView.cs) | 同期官方起止日期作为一对使用，缺失或冲突时保留记录。概览与期次列表一致 |
| [x] 55 · 幽境命座 | [队伍成员](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Web/Hoyolab/Takumi/GameRecord/HardChallenge/HardChallengeAvatar.cs) | 只显示确切的 0 至 6 命。缺值、布尔值、越界不当成零命或满命 |
| [x] 56 · 周期长列表 | [历史集合](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/HardChallenge/HardChallengeService.cs) | 只构建可见期次，选中项和日期标题变化可刷新。切换不同角色时旧回调失效 |
| [x] 57 · 历史摘要 | [本地战绩读取](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/RoleCombat/RoleCombatService.cs) | 三类战绩按期号倒序逐行投影。大档分批让出主线程，过期停止，游标可靠关闭，完整数据只在选中时重建 |

50–57 由 [dev 的 7da2790](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49784484866) 通过 110 套主机回归、仓库检查、原生 Lint 和 HAP 构建。交互步骤见[成就](ACHIEVEMENT_BROWSING.md)、[祈愿](WISH_HISTORY_OFFLINE_2026-10-05.md)和[周期挑战](CHALLENGE_PERIODS.md)。

## 洞察刷新与长列表

- [x] **58 · 离线洞察跟随归属**。Windows [CreateSeries](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/AccountInsights/AccountInsightsHistoryService.cs#L39-L60) 按 UID 查询祈愿档案。鸿蒙按 UID 只读定位单个档案，并核对数据库还原版本。页面隐藏、切语言、换角色或档案被替换时，过期数据不得发布或复制。
- [x] **59 · 统一图表与期次读取**。剧诗和幽境图表只请求期号、开始时间和当行原文，分别按有效记录及难度保留最近 12 个点。检查分批让出、旧请求中断与游标关闭。复用期次行时同时更新日期、选中状态和点击回调。

58–59 由 [dev 的 c6be002](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49787184481) 通过 111 套回归和另三项检查。合成 SQLite 档案覆盖了 2,048 行祈愿在首次让出时取消，以及周期统计得到第 12 个有效点后立即停止。见[页面生命周期](../tests/account-insights-lifecycle.cjs)和[历史读取](../tests/challenge-history-stream.cjs)。

## 应用入口

- [x] **60 · 成就导入链接**。对照 [Windows 协议处理](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Core/LifeCycle/AppActivation.cs#L330-L359)。[固定链接](ACHIEVEMENT_BROWSING.md#从外部打开-uiaf-粘贴入口)只显示当前窗口的系统粘贴入口。检查前后台、重复请求、无档案、错路径与切档，不自动读剪贴板或写档。

第 60 项已通过 [dev 的 cbe4d67](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49787958755) 的 111 套主机回归、仓库检查、原生 Lint 和 HAP 构建。[解包与性能记录](TESTING.md#开发分支打包与性能复查)列出了设备仍需验证的部分。

## 已完成批次

前 40 项的原始差距固定对照 [Windows ae39e13cf](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/tree/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb) 和[鸿蒙 1414d1e](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/tree/1414d1eec55ce730b04903588c94ef11d151df87)。配套[命令核对表](PORT_PARITY.md)覆盖 63 个文件中的 240 条命令。前 40 项已通过 CI。设备覆盖情况见 [12 月 16 日 MatePad Pro 记录](DEVICE_VALIDATION_2026-12-16.md)。另需在手机窄窗、英文及大字号下复验本轮新增界面。

<details>
<summary>展开第 1–40 项的源码依据、实施顺序和验收记录</summary>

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

- [x] **09 · P1 · 角色技能与命座的术语解释**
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

## 第二轮复查

第 18 至 29 项对照同一版本的 Windows 源码和[鸿蒙 34a0ce4](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/tree/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a)。首轮 17 项继续单独保留，便于回查原来的差距。第二轮优先修复旧档案显示、冷启动和单条写入，再处理图鉴和祈愿收藏的交互。

- [x] **18 · P1 · 旧角色档案恢复圣遗物图标和基础信息**
  - Windows 的[物品映射](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/AvatarInfo/Factory/SummaryReliquaryFactory.cs#L48-L64)、[图标名](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Model/Metadata/Converter/RelicIconConverter.cs#L11-L14)与鸿蒙的[CharacterPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/pages/CharacterPage.ets#L1024-L1034)、[CharacterService](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/service/CharacterService.ets#L540-L555)对照。
  - 旧页面截掉图标的部位后缀。保留完整名称，按 ID 从已有的只读索引补齐缺失的部位、套装和星级，冲突时不借用其他物品。
  - 核验 75544 对应的 15001 套装、五星与 _4 图标。检查名称本地化、未知物品、索引复用、切档和原始记录不变。

- [x] **19 · P1 · 角色自身突破阶段**
  - Windows 的[突破标记](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/AvatarInfo/Factory/Builder/AvatarViewBuilderExtension.cs#L103-L112)、[名片](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/AvatarPropertyPage.xaml#L907-L917)与鸿蒙的[CharacterNameCard](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/components/CharacterNameCard.ets#L154-L169)、[CharacterService](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/service/CharacterService.ets#L602-L605)对照。
  - 已解析突破阶段，名片没有显示。用档案实值显示文字和六段标记，窄窗优先文字，缺字段不能按等级推断。
  - 同为 80 级时区分五阶和六阶。检查已知零阶、未知、同 ID 替换、深浅色和读屏。

- [x] **20 · P1 · 剧诗与幽境冷启动可见敌人资料**
  - Windows 的[剧诗敌人](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/RoleCombat/EnemyView.cs#L13-L17)、[幽境怪物](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/HardChallenge/MonsterView.cs#L13-L19)与鸿蒙的[RoleCombatPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/pages/RoleCombatPage.ets#L411-L444)、[HardChallengePage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/pages/HardChallengePage.ets#L324-L330)、[WikiMetaService](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/service/WikiMetaService.ets#L725-L729)对照。
  - 图标命中依赖是否先打开图鉴。改为敌人可见时共享按需加载的本地索引，保留全名与等级，名称有歧义时保留占位。
  - 冷启动模拟离线档，核对浪涛锚定者、铁甲熔火帝皇、蕴光月守宫。导入链接不发请求，切期和切档后丢弃过期结果。

- [x] **21 · P1 · 成就单条更新避免全档重读**
  - Windows 的[单行状态](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Achievement/AchievementView.cs#L32-L44)、[保存后汇总](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Achievement/AchievementViewModel.cs#L410-L422)与鸿蒙的[AchievementPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/pages/AchievementPage.ets#L175-L217)、[AchievementPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/pages/AchievementPage.ets#L387-L400)、[AchievementRepo](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/data/repo/AchievementRepo.ets#L225-L239)对照。
  - 数据库已能单条写入，页面仍重新读档和建行。用已提交的进度和时间更新列表、分类统计与奖励，保留冲突恢复。
  - 用约 2,000 条离线样本检查整档读取、行重建和通知次数。验证筛选、排序、委托、撤销、写失败、切档以及过期菜单。

- [x] **22 · P1 · 祈愿收藏按星级一次分组和逐行加载**
  - Windows 的[分组](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/GachaLog/Factory/GachaStatisticsFactory.cs#L191-L197)、[分区](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/GachaLogPage.xaml#L582-L657)与鸿蒙的[GachaLogPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/pages/GachaLogPage.ets#L2389-L2436)、[GachaCollectionService](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/service/GachaCollectionService.ets#L70-L83)对照。
  - 旧页面对同一数组反复筛选并一次创建全部图标。为每份收藏快照预先分组，按内容宽度计算列数，让原生列表按需创建行。
  - 各星级稳定按数量排序。检查切换未获得开关、切档、语言、窗口宽度。缩放不重新统计，首屏行数由视口决定。

- [x] **23 · P2 · 未获得条目与类别徽标**
  - Windows 的[收藏模板](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/GachaLogPage.xaml#L298-L315)、[元素](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Model/Metadata/Avatar/Avatar.cs#L146-L156)、[类别](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Model/Metadata/Weapon/Weapon.cs#L106-L116)与鸿蒙的[GachaStatistics](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/model/GachaStatistics.ets#L123-L130)、[GachaLogPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/pages/GachaLogPage.ets#L2431-L2471)对照。
  - 旧图标无法一眼区分是否获得，单次计数隐藏。复用既有资料中的元素与类型，未获得图标降低不透明度，保留清晰的数量和名称。
  - 同屏核对 0、1 与多次获得。检查长英文名、未知图标、无障碍名称、浅深色和不增加元数据读取。

- [x] **24 · P2 · 剧诗独立成绩徽章**
  - Windows 的[最佳记录](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/RoleCombatPage.xaml#L383-L390)、[难度](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Model/Intrinsic/RoleCombatDifficultyLevel.cs#L7-L24)与鸿蒙的[RoleCombat](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/model/RoleCombat.ets#L95-L115)、[RoleCombatPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/pages/RoleCombatPage.ets#L274-L282)对照。
  - 此前解析了 heraldry 却未展示。徽章等级使用独立值和本地化文字，避免与挑战难度、最高幕数或圣牌数量混淆。
  - 覆盖徽章与难度不同、明确零值、旧档缺失、未知等级和中英文。

- [x] **25 · P2 · 评分编辑器保留命名并显示本地化名称**
  - Windows 的[预设与命名](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Dialog/BackpackReliquaryScoreConfigDialog.xaml#L19-L70)与鸿蒙的[ReliquaryScoreEditor](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/components/ReliquaryScoreEditor.ets#L27-L78)、[BackpackPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/pages/BackpackPage.ets#L1373-L1397)对照。
  - 评分编辑器和背包详情尚有固定中文及不准确的保存提示。区分内置名称和用户数据，按当前语言显示标签，保护未保存的草稿。
  - 测试同名自定义方案、空白通用预设、确认和取消删除、切换方案后的迟到事件、未知属性，保持原评分及序列化。

- [x] **26 · P2 · 怪物图鉴回车识别唯一完整名称**
  - Windows 的[搜索词](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/Control/AutoSuggestBox/SearchTokens.cs#L67-L72)、[名称过滤](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Wiki/MonsterFilter.cs#L31-L36)与鸿蒙的[WikiMonsterPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/pages/WikiMonsterPage.ets#L312-L320)、[WikiNameSearch](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/model/WikiNameSearch.ets#L53-L62)对照。
  - 完整名称作为自由文本时会混入相似条目。仅在唯一完整匹配时转为明确 ID，保留重名候选和部分匹配。
  - 草史莱姆 101 与大型草史莱姆 102 分开，简中、英文、输入法、同名 ID 和混合筛选都要验证。

- [x] **27 · P2 · 角色与武器目录、突破材料品质提示**
  - Windows 的[角色网格](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/WikiAvatarPage.xaml#L216-L230)、[材料](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/WikiWeaponPage.xaml#L164-L182)与鸿蒙的[WikiCatalogCells](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/components/WikiCatalogCells.ets#L16-L80)、[WikiWeaponPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/pages/WikiWeaponPage.ets#L874-L889)对照。
  - 网格与材料行缺少可见品质。用已有星级、主题资源和可读文字，未知品质留空。
  - 风鹰剑的材料 114004、112016、112013 分别为 5、4、3 星。核对复用、窄屏、主题和无品质怪物。

- [x] **28 · P2 · 名片长说明完整阅读**
  - Windows 的[名片说明](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/WikiAvatarPage.xaml#L921-L925)与鸿蒙的[WikiAvatarPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/pages/WikiAvatarPage.ets#L1923-L1935)对照。
  - 名片标题和三行说明会被截断。保留完整标题、可换行说明以及清晰的文字背景，图片加载和失败均不影响阅读。
  - 用久岐忍与芙宁娜名片、英文长文本、窄屏和大字体核对，切换角色时旧请求不能覆盖新名片。

- [x] **29 · P2 · 图鉴详情回到顶部**
  - Windows 的[回顶](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/WikiAvatarPage.xaml#L1099-L1106)与鸿蒙的[WikiAvatarPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/34a0ce4ce9d397cf40fe9f6fb16a229ab1f7cd9a/entry/src/main/ets/pages/WikiAvatarPage.ets#L1342-L1369)对照。
  - 长详情缺少回顶操作。滚动超过可见区再出现按钮，使用原生滚动和统一动效，避免每帧刷新整个页面。
  - 检查手机和宽屏，减少动态效果时直接定位。切换角色、返回目录及展开语音或故事时保持正确状态。

## 第三轮复查

第 30 至 40 项对照 [鸿蒙 bf15b96](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/tree/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e)。重点核对异常路径与重新进入页面后的数据归属。涉及可选元数据的功能，区分明确零值、尚未取得和无法核实三种情况。

- [x] **30 · P1 · 区分未核实的 UP、有效间隔与零获得**
  - Windows 的[颂愿期次](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/GachaLog/Factory/GachaStatisticsFactory.cs#L130-L161)、[间隔](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/GachaLog/Factory/TypedWishSummaryBuilder.cs#L115-L159)与鸿蒙的[GachaStatisticsService](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/service/GachaStatisticsService.ets#L55-L115)、[GachaLogPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/pages/GachaLogPage.ets#L995-L1015)对照。
  - 活动颂愿的物品为六位编号，原匹配器拒绝所有这类编号。随包期次暂无对应名单，不能从空表推断 UP、歪或保底。只接受原池号与时间相符、编号类型正确的显式清单。
  - 无有效样本时用「—」。未知五星不得被计入跨越它的合并间隔，后续确认 UP 后可开始下一段。保留普通统计和原始记录。

- [x] **31 · P2 · 祈愿统计和档案操作的简中、英文与窄屏阅读**
  - Windows 的[统计卡](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Specialized/StatisticsCard.xaml#L173-L220)、[进度](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Dialog/GachaLogRefreshProgressDialog.xaml#L16-L31)与鸿蒙的[GachaLogPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/pages/GachaLogPage.ets#L917-L929)、[GachaLogPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/pages/GachaLogPage.ets#L1193-L1255)、[GachaLogPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/pages/GachaLogPage.ets#L1583-L1651)对照。
  - 卡片折叠状态、读屏和进度面板仍有固定中文。复用既有标签，长标题可完整读取，窄屏保留按钮触控高度。
  - 检查简中与英文的列表、网格、统计、全量和增量结果，读屏能区分不同星级与实际总数。

- [x] **32 · P1 · 首次使用时原地重试资源索引**
  - Windows 的[引导流程](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Guide/GuideViewModel.cs#L485-L497)与鸿蒙的[DownloadLibraryService](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/service/DownloadLibraryService.ets#L134-L158)、[LibraryDownloadControls](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/components/LibraryDownloadControls.ets#L203-L265)、[FirstUseGuide](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/components/FirstUseGuide.ets#L89-L96)对照。
  - 初始化失败后引导只显示文字，无法直接重试。区分索引读取失败、应用内暂存与跳过下载。
  - 模拟首次失败、再次成功、快速点按和离开页面。重试只恢复索引，不擅自开始批量下载。

- [x] **33 · P2 · 清理缓存后同步刷新系统占用**
  - Windows 的[清理后统计](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Setting/SettingStorageViewModel.cs#L199-L205)与鸿蒙的[SettingPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/pages/SettingPage.ets#L850-L881)、[DownloadLibraryPanel](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/components/DownloadLibraryPanel.ets#L35-L65)对照。
  - 媒体或重复图片清理结束时，存储页总计可能停留在旧值。清理完成后同步刷新，外部下载目录仍独立计量。
  - 系统占用从 80 MiB 降到 20 MiB 的模拟结果无需切页即可看到。旧测量结果不得覆盖新值。

- [x] **34 · P2 · 缓存遍历按需启动、取消与部分失败提示**
  - Windows 的[目录统计](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Setting/SettingFolderViewModel.cs#L22-L60)与鸿蒙的[SettingPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/pages/SettingPage.ets#L767-L778)、[MediaCacheService](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/service/MediaCacheService.ets#L156-L190)对照。
  - 进入设置便开始递归读文件，离开页面后仍继续，不可读目录可能显示零。改为存储内容可见时测量，并限制读取时间。
  - 用大量模拟文件检查中途离开后的额外读取、超时、符号链接及读失败。只读取既有白名单，不改变清理边界。

- [x] **35 · P1 · 首页便笺拒绝旧分页回调**
  - Windows 的[选中索引](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Card/DailyNoteCard.xaml#L184-L197)、[列表发布](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/DailyNote/DailyNoteViewModelSlim.cs#L81-L90)与鸿蒙的[HomeDailyNoteCard](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/components/HomeDailyNoteCard.ets#L61-L79)、[HomeDailyNoteCard](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/components/HomeDailyNoteCard.ets#L262-L273)对照。
  - 当前按身份恢复角色，但旧翻页事件仍可能把新顺序中的另一个角色选中。
  - 模拟甲、乙重排到乙、甲后旧索引迟到，确保展示角色、刷新时间与入口保持一致。

- [x] **36 · P1 · 统一公告与首页兑换码弹层**
  - Windows 的[兑换码浮层](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/AnnouncementPage.xaml#L984-L1030)、[复制结果](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Home/AnnouncementViewModel.cs#L477-L489)与鸿蒙的[Index](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/pages/Index.ets#L265-L353)、[AnnouncementPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/pages/AnnouncementPage.ets#L94-L166)对照。
  - 两处浮层固定宽度，复制失败处理与手机返回行为不同。共用原生自适应内容和复制逻辑。
  - 检查 320 vp、键盘 Esc、系统返回、剪贴板拒绝、关闭后旧结果以及文本可选择性。

- [x] **37 · P1 · 周历区分项目读取失败和无项目**
  - Windows 的[周视图](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Calendar/CalendarViewModel.cs#L53-L67)、[读取条目](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/Cultivation/CultivationServiceExtension.cs#L15-L31)与鸿蒙的[CalendarWeekService](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/service/CalendarWeekService.ets#L138-L157)、[CalendarWeekService](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/service/CalendarWeekService.ets#L241-L272)对照。
  - 读取失败时使用全局时区或清空高亮会误导用户。项目读取失败应保留可确认的内容并提示重试，不能沿用其他项目的材料。
  - 跨 UTC+8 周一与 UTC−5 周日的边界，分别模拟项目、条目失败、恢复和正常空记录。

- [x] **38 · P2 · 周历隐藏时合并重复刷新**
  - Windows 的[周期数据](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Calendar/CalendarViewModel.cs#L159-L176)与鸿蒙的[HomeCalendarCard](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/components/HomeCalendarCard.ets#L32-L86)、[CalendarPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/pages/CalendarPage.ets#L100-L113)对照。
  - 隐藏期间多个版本变化仍触发全量计算。记录待刷新状态，恢复前台再读取。
  - 同日返回只补一次刷新。验证跨日、语言、手选日期和销毁后的迟到请求。

- [x] **39 · P1 · 图鉴缺失时正确计入周本树脂**
  - Windows 的[消耗分类](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/Cultivation/CultivationResinStatisticsService.cs#L65-L76)、[树脂换算](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Cultivation/ResinStatistics.cs#L56-L58)与鸿蒙的[CultivationViewModel](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/viewmodel/CultivationViewModel.ets#L678-L723)、[ResinStatisticsService](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/service/ResinStatisticsService.ets#L275-L319)对照。
  - 图鉴空缺时列表有背包参考品质，统计却可能把周本计为世界首领。统计与材料行应共享已核实的品质。
  - 世界等级 9 缺少 3 个东风之翎 113003 时，核对 2 场和 120 树脂。覆盖部分缺失、全部未知、备齐撤销及切世界等级。

- [x] **40 · P2 · 库存编辑始终显示并核对写入对象**
  - Windows 的[材料编辑](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/CultivationPage.xaml#L572-L590)、[编辑绑定](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/Cultivation/InventoryItemView.cs#L21-L31)与鸿蒙的[CultivationPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/pages/CultivationPage.ets#L1134-L1139)、[CultivationPage](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/blob/bf15b9610b6cfa9d23a7c6ddde625de6f6d1595e/entry/src/main/ets/pages/CultivationPage.ets#L1173-L1205)对照。
  - 搜索后隐藏了已选材料，仍可能更新之前的库存。显示本地化名称与编号，筛选或项目变化后保护草稿。
  - 选大英雄的经验再搜索摩拉、无结果、重新选中和同编号项目刷新。验证迟到提交不写入其他材料。

## 验收记录

- [基线 CI 49723970850](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49723970850) 通过 104 套主机回归、API 26 构建和原生检查。未签名 HAP 为 96,818,010 字节，原生检查 0 错误、16 条性能警告。
- [第 01、02、03、04、05、07 项 · d1fe90c](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49725839544) 104 套主机回归通过。32,768 条重复祈愿只查找 32,768 次，得到 1 项计数，期间检查有效性 18 次。1,024 个养成目标中两次勾选用了 6 次查询，只通知 2 行变化。角色面板核对了突破前后和精炼 1、5，武器搜索以中英文及随包数据核对。
- [第 08、10、11、13 项 · ad7adbc](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49726607761) 104 套主机回归通过。验证了图鉴选中项与草稿目标独立，养成首次引导只在读取成功且无项目时出现，结构化建议与自由文本共用上限，背包排序在分类间往返保留。
- [第 12、15 项 · c59622a](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49727313948) 104 组回归通过。角色网格复用已有等级与天赋摘要，检查单行更新和失效。周历分别验证养成、活动和无生日状态。
- [第 06、14、16、17 项 · 34a0ce4](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49728657762) 105 套回归通过。补查背包中英文条件、五项上限、水平滚动边缘材质、评分中点取偶、未激活属性和主题。三个图鉴检查键盘、输入法与过期选择，成就菜单检查跨档保护。色标用鸿蒙原生叠色，中间色舍入与实机观感待比对。
- [第 09、18、19、20、21、22、23、24、25、26、27 项 · 21a5cdf](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49731171768) 107 套回归和 API 26 构建通过。术语使用同版元数据的 58 条中英文释义。核验圣遗物图标、突破阶段、敌人索引、徽章、评分命名和图鉴筛选。2,000 行成就点按 3 次，0 次整档重读、3 行重建、2 次局部通知、1 次结构通知。4,096 项祈愿收藏首次分组读取 4,096 次星级，按 4 列取 3 行仅访问 12 项，缩放时额外读取星级 0 次。
- [第 28、29 项 · bf15b96](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49731803198) 107 套回归、API 26 HAP、原生检查与仓库检查通过。名片原图和横幅用相同标识核对，图片未返回时可先读文字。阿贝多特殊命座链接仅在本地化标题、标识和已验证的命座资料相符时打开。SQLite 计划在单条更新路径使用 idx_achievement_entries_lookup 的两列，未扫描全表或临时排序。结构版本 11 的建索引、写版本和提交故障均能回滚重试。
- [第 30、31、32、33、34、35、36、37、38、39、40 项 · 4525289](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49735224612) 108 套主机回归、仓库约束、原生检查和 HAP 构建全部通过。27 份离线参考表逐字节核实。10,000 个模拟缓存文件在隐藏时读取 0 次，4 种中断后额外读取 0 次。东风之翎缺口 3 个时，世界等级 9、5 分别估算 120、180 树脂。勾选及撤销时核对 SQLite 状态，两张资料表各读取 1 次。周历和首页卡片分别覆盖时区冲突、隐藏重返及迟到结果。
- [补充验证 · 9be02b6](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49736096785) 周历用两个项目、2,048 个目标、6,144 条材料做 SQLite 回归。先取项目，再取轮换材料，2 次查询返回 1 行项目和 2,048 行相关材料，命中 1,024 个目标。执行计划使用两个覆盖索引，没有全表扫描和临时排序。数据库结构版本 12 的两个索引在同一事务升级，备份仍导出结构版本 10。
- [还原与大档复核 · 29e1857](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49739012295) 同一进程还原期间拒绝了 7 类成就写入，未开启写事务。还原成功后，同编号、同 UID 的旧祈愿确认不能删除新记录，中断的导入整批回滚。100,001 条记录的语言切换样本在页面隐藏期间未重读，恢复后总览和期次共享一次整档读取，长期缓存上限不变。另核对同一未收录物品编号的多种星级，导出保留原值。
- [跨窗口写入复核 · e40f58a](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49739703963) 108 套回归通过。用合成 SQLite 数据模拟同一进程还原前后的两个窗口。原背包档案头与还原结果完全一致时，旧操作写入 0 次，新读取的条目可正常编辑。养成项目、库存、计算草稿和 UIIF 预览均核对还原前后的数据归属。原生检查覆盖 441 份源码，0 错误、16 条性能建议。设备上的实际窗口交互、帧率与清理中断仍需复测。
- [平板复测 · d54be1b](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49762047090) 完成同签名覆盖安装。见[实测记录](DEVICE_VALIDATION_2026-12-16.md)中的词条、立绘、圣遗物、挑战头像、武器逐屏核对和切页内存采样。
- 后续设备验证沿用[离线复测清单](TESTING.md#2026-12-16-离线移植验证)，优先补英文、窄窗口与大字号布局，并在可丢弃的测试档案中验证多窗口还原和清理中断。

</details>
