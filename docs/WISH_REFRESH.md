# 祈愿拉取与中断恢复

在「祈愿记录」选中常规祈愿或颂愿，再用刷新按钮或手动链接导入。弹出的窗口按当前卡池展示新取得的一页物品。同一把武器连续出现多次时，每一抽都有独立位置。成功后窗口会短暂停留并自行收起。账号刷新结果可以从菜单按需查看，不在总览里常驻显示技术信息。

- 点「取消」会停止本次拉取。网络请求可能仍在结束，返回的数据不会当作下一次刷新的结果。
- 某个池中断时，此前已完成的池保留。账号刷新可以只重试失败的池，也可以关闭提示后重新刷新全部。手动链接失败时重新打开输入框，不会改为刷新已登录账号。
- 断网时原有祈愿仍能查看。未完整取得的池不覆盖本地历史，重试不会因为已经写入了第一页而漏掉后面的抽取。
- 单次合法空响应不会抹掉历史。旧版本留下的断档如果已在本地最新记录之前，可用全量刷新核对服务器仍然可返回的区间。

## 源码对照

Windows 参考采用 Remastered `ae39e13cf`，只比对界面、分页和本地归档语义。

| Windows 依据 | 鸿蒙实现 |
| --- | --- |
| [刷新窗口](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Dialog/GachaLogRefreshProgressDialog.xaml#L15-L32)和[进度通知](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Dialog/GachaLogRefreshProgressDialog.xaml.cs#L15-L20) | [居中窗口](../entry/src/main/ets/components/WishRefreshDialog.ets)每行 5 项，图标最大 60 vp，保留品质边框、物品名与数量角标。短窗口滚动内容，操作按钮独立 |
| [普通和颂愿页大小](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/GachaLog/GachaLogTypedQueryOptions.cs#L13-L14)、[重置本页](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/GachaLog/GachaLogFetchContext.cs#L40-L76)、[颂愿物品](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/GachaLog/BeyondGachaLogFetchContext.cs#L64-L85) | [获取服务](../entry/src/main/ets/service/GachaLogService.ets)在同一查询池内按游标继续。普通页 20 条，颂愿页 5 条。先验证角色、池型、物品和记录标识，再发布本页。切池时清除前一池的图标 |
| [普通分页和保存](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/GachaLog/GachaLogService.cs#L168-L225)和[颂愿分页和保存](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/GachaLog/GachaLogService.cs#L241-L298) | 收到完整尾页或达到旧记录边界才提交本池。仅按记录身份去重，跨页重叠不重复计算。全量使用[仓库事务](../entry/src/main/ets/data/repo/GachaRepo.ets)，保留区间之外的历史 |
| [进度窗口生命周期](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ViewModel/GachaLog/GachaLogViewModel.cs#L267-L349) | [页面](../entry/src/main/ets/pages/GachaLogPage.ets)在各个页签共用一个模态窗口。[视图模型](../entry/src/main/ets/viewmodel/GachaLogViewModel.ets)为每次拉取分配独立取消状态，切号、还原、离页和迟到回调要核对所属请求 |

[进度快照](../entry/src/main/ets/model/RefreshProgress.ets)只对当前批次构建图标，同一批里的重复物品复用名称和图片查询。页面收到的是独立的进度对象，不会被后续页原地修改。使用鸿蒙原生[全屏模态层](https://developer.huawei.com/consumer/en/doc/harmonyos-references/ts-universal-attributes-modal-transition/)居中放置内容，沿用全局浮层材质及[减少动态效果](MOTION.md)。

## 本地档案读取

切换祈愿档案时，下拉选项同时核对档案和 UID。若另一窗口更新了列表或还原了备份，请重新打开菜单。旧菜单和尚未确认的删除操作不会转而作用于新档案。

选档或读取失败时，使用页内「重试」重新读取本地记录。如果导入、刷新或删除已成功，随后读取页面失败，会保留已提交的结果并提示已保存。重试只读取当前档案，无需重新导入文件或重复删除。设置里的 UIGF 导入也采用同样的处理。

统计、历史期次和单池明细一起核对档案编号、UID 和还原前后所属的数据库版本。切池可复用同一档案的历史快照。超过缓存上限的部分从原档案重新读取，途中切档会停止旧查询。即使备份里有相同编号和 UID，还原前的快照也不能用于新页面。

增量刷新拿到首个非空且归属有效的响应后，读取一次该 UID 的本地记录，按查询池计算最新编号。编号保留为十进制字符串。角色活动双池使用同一边界，常规与颂愿使用独立的记录标识。所有池都是空响应时可以跳过这次边界读取。全量刷新沿用覆盖区间的事务校验。

既有记录仍逐条检查冲突，但不为找最大编号排序。只有与响应重叠且没有物品编号的旧记录才需要补查元数据。读取过程中可以取消，每个池完成后释放对应的临时索引。写入事务仍独立核对数据库的最新状态。

## 验证

[分页回归](../tests/gacha-refresh-stream.cjs)用合成响应和内存 SQLite 验证超过 40 条后的换页、长整型记录、重叠、异常归属、取消、全量替换失败与后续增量补全。[页面事件](../tests/offline-gacha-access.cjs)核对相同物品、手动链接失败、延迟关闭、过期重试、两个窗口的取消隔离及保留原档。仅在实际设备上验证原生模态手势、键盘、背景材质与图片出现时机。不要把实际链接、账号或截图放入仓库。
