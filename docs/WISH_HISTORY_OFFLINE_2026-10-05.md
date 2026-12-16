# F12 — 离线祈愿 UP 历史与倒计时

## 范围

新增 `pages/WishHistoryPage`（支持 `embedMode`）。它从已选择的本地游戏数据读取卡池、角色和武器元数据，无需登录、UID、抽卡档案、云统计或在线请求。它描述物品的 UP 历史，不推算未来复刻。

功能：五星角色、四星角色、五星武器、四星武器四个分类；按名称或 ID 搜索；按最近 UP **结束时间**从旧到新排序（相同时间按 ID 稳定排序）；选择物品后查看逐期卡池、版本、上/下半、起止日期与原始池类型。未知物品保留 `#ID`，不制造名称、图标或可用的图鉴详情。

## 上游依据

只读核对 `SnapHutaoRemasteringProject/Snap.Hutao.Remastered` 的提交 `3f0d1f363a8226cccd76f0f66f599e729b0f214c`，不是 DGP-Studio 默认分支。

- [GachaLogWishCountdownService.cs](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/3f0d1f363a8226cccd76f0f66f599e729b0f214c/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/GachaLog/GachaLogWishCountdownService.cs)，blob `7ebeef1ebf2ffa595245518f0ef183e0d3004f7f`：忽略尚未开始的期次，按角色/武器、橙/紫 UP 列表分组
- [Countdown.cs](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/3f0d1f363a8226cccd76f0f66f599e729b0f214c/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/GachaLog/Countdown.cs)，blob `7efae5e21e627469a0e2e99b438fe520adebcfd7`：使用最近期次的 `LastTime`，天数向零截断
- [CountdownHistory.cs](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/3f0d1f363a8226cccd76f0f66f599e729b0f214c/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/GachaLog/CountdownHistory.cs)，blob `60f656537ecb8f4970b4129e5b3e4d4e483e3d03`：`LastTime = gachaEvent.To`
- [AvatarIds.cs](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/3f0d1f363a8226cccd76f0f66f599e729b0f214c/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Model/Metadata/Avatar/AvatarIds.cs)，blob `e58e72ad6370e7d768ad6c94afd4661bb92a897e`：角色排除名单
- [WeaponIds.cs](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/3f0d1f363a8226cccd76f0f66f599e729b0f214c/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Model/Metadata/Weapon/WeaponIds.cs)，blob `93684deb1c4f3ab0eb1e19b6dd943a6e1f526aa7`：五星武器排除名单；四星武器仍纳入

排除角色：`10000003, 10000016, 10000041, 10000042, 10000035, 10000069, 10000079, 10000109, 10000006, 10000021, 10000015, 10000062`。

排除橙色 UP 武器：`11501, 11502, 12501, 12502, 13502, 13505, 14501, 14502, 15501, 15502, 15515, 15518`。

## 边界与明确适配

- 事件从开始时刻起计入；`now >= to` 视为结束。忽略非有限、零、逆序或越界时间，忽略非五位武器/八位角色整数 ID
- 历史按开始时间倒序，保留最近期次结束时间作为 `LastTime`；列表按 `LastTime` 升序，稳定 ID 次序
- 同一物品在相同 `from/to` 的多个卡池合为一次 UP，但详情保留所有不同池类型、名称、版本和期次；重复元数据行也去重
- Windows 的整数天语义保留；不足一天明确显示“剩余不足 1 天”或“结束不足 1 天”，不会把刚结束的卡池误标为正在 UP
- 重叠期次中仍有有效进行中的卡池时，以进行中的结束时间显示剩余天数；历史 `LastTime` 仍保持 Windows 口径
- 日期固定东八区，不因设备时区或夏令时跨日；该页面没有账号地区，也不暗示国际服时间
- 对照 Windows [倒计时卡片](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Specialized/CountdownCard.xaml#L63-L104)与[时间文案](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/GachaLog/Countdown.cs#L18-L40)。列表展示物品、间隔、最近结束的期次和 UP 次数。重叠活动的期次与结束日期取同一条记录。未知名称用 `#ID`，忽略项计数留给回归检查
- 进入「祈愿记录 → UP 历史」即可查阅。简中和英文使用同一份[期次与倒计时数据](../entry/src/main/ets/service/WishHistoryService.ets)，由[显示文案](../entry/src/main/ets/common/FeaturedWishLabel.ets)区分正在进行、已结束、单日和多日
- `WikiMetaService` 会把暂时读不到的期次返回为空数组。首次没有可用资料时提供重试。有旧内容时保留已有列表、所选物品与关键词。仅有未来活动或没有合格物品的有效数据会清除旧项。系统时间回到旧快照之前时重新读取，失败时不展示未来活动

## 页面与生命周期

- 内容区宽度达到 840 vp 时并列展示目录和详情，系统返回交给外层。窄屏打开详情时保留原列表。点返回、按 Esc 或使用系统返回后，可继续从当前搜索结果的位置浏览
- 两个列表均使用 `LazyForEach`；原生按钮/搜索/分类触控高度至少 44vp，使用主题资源色与悬停反馈
- 元数据读取按请求序号归属，过期请求的结果、异常和 `finally` 不能覆盖新请求；隐藏/分离页面使旧请求失效
- 共用前台时钟，仅在倒计时变化或活动开始时唤醒。一次开池读取失败后不会反复安排已经过去的时刻。用户可手动刷新，返回前台时也会重试。历史横幅不会随时间标签重建
- 图鉴动作仅限已识别的物品。向角色或武器页只传物品编号，由目标页核实身份。跳转完成前的连点只处理一次，切换物品后旧按钮和旧错误提示失效。祈愿页签和独立页面分别在本窗口处理返回

## 验证

GitHub CI 执行[离线 UP 历史](../tests/wish-history.cjs)及[图鉴导航](../tests/wiki-route-ownership.cjs)。它们使用实际随包资料、简中与英文资源和合成期次，核对同一物品的同期合并、跨池类型、时间边界、资料读取竞态和跳转范围。主机检查不代表实际设备手势、布局和读屏效果。

设备复验时在横屏平板和手机窄窗搜索同一物品，打开一期跨两个卡池的记录，检查期次、剩余时间和读屏内容。切换语言、返回、断网重进页面，确认筛选仍对应可用记录，图片缺失不妨碍阅读。

## 文件

- `entry/src/main/ets/model/WishHistory.ets`
- `entry/src/main/ets/service/WishHistoryService.ets`
- `entry/src/main/ets/viewmodel/WishHistoryViewModel.ets`
- `entry/src/main/ets/pages/WishHistoryPage.ets`
- `entry/src/main/ets/pages/WikiAvatarPage.ets`（仅路由消费与读取归属）
- `entry/src/main/ets/pages/WikiWeaponPage.ets`（仅路由消费与读取归属）
- `tests/wish-history.cjs`
- `tests/wiki-route-ownership.cjs`
- `docs/WISH_HISTORY_OFFLINE_2026-10-05.md`

## 2026-12-16 补充 · 祈愿记录中的历史期次

「祈愿记录 → 历史」展示所选档案的抽取结果。上文的「历史 UP」按公开期次查询，两处数据范围不同。

- 选中一期后，实际获得的角色显示元素图标和名称，武器显示类型。徽标与角色、武器收藏页共用[编号映射](../entry/src/main/ets/model/GachaStatistics.ets)。未知编号、无法消歧的同名记录及未识别的元素或武器类型保留原有文字和数量，省略对应徽标。
- 单条明细和期次列表按[原始池号](../entry/src/main/ets/common/GachaPoolLabel.ets)区分 301 与 400，400 显示「角色活动祈愿-2」。总览与保底间隔仍合并计算。导出字段保持不变。
- [期次汇总](../entry/src/main/ets/service/GachaHistoryService.ets)建立一次图鉴索引，重复抽取只累加计数。仅统计 UP 时跳过徽标读取。[历史组件](../entry/src/main/ets/components/GachaPeriodBrowser.ets)只为选中期次分组，徽标使用随包预览。读屏按组读取物品名、元素或武器类型和获得次数。

[主机用例](../tests/gacha-collection.cjs)覆盖混合角色与武器的集录期次、同名未知物品、切换语言、重复抽取和单条明细的池名。设备复验可在同一期切换简中与英文，检查窄窗换行、读屏顺序、无徽标项与次数，并连续切换期次确认图标随选中项更新。

## 祈愿总览的结果提示

在「祈愿记录 → 总览」展开卡池，长按列表或网格中的物品，也可用读屏查看名称、时间和抽数。抽数沿用当前展示模式，无法确认时显示「—」。明确命中当期 UP 时标注「UP」，上一个五星明确未命中且本次命中时标注「保底 · UP」。明确未命中时标注「非 UP」。期次或物品信息不足时省略结果标记。

[物品单元格](../entry/src/main/ets/components/GachaSummaryCell.ets)在图标缺失、尚未加载或解码失败时显示名称首字，名称为空时显示星号。切换列表与网格、快速滚动后，核对长按提示、读屏内容与当前物品一致。可用[离线回归](../tests/offline-gacha-access.cjs)检查同编号替换、迟到图片、解码失败和生僻字首字。原生长按与读屏效果需在设备上复验。
