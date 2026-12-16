# 数据存储与文件互通

本文按当前工作区源码说明数据归属与文件交换。格式边界以对应编解码器和服务为准。

## 存储与档案归属

业务主库为 `snap_hutao.db`，当前 schema 为 12，由 [RelationalStoreHelper](../entry/src/main/ets/data/db/RelationalStoreHelper.ets) 顺序迁移。页面经 ViewModel/Service 使用 Repo，新增读取应沿用现有入口，避免在页面另算 SQL、计数或数据身份。

| 数据 | 归属与主要入口 |
| --- | --- |
| 登录账号、绑定角色 | `user_accounts` / `user_game_roles`；当前账号和默认游戏 UID 存在 `PreferencesStore`。凭据经 `TokenVault` 保存，账号切换与异步请求归属由 `UserService` 管理。 |
| 祈愿 | `gacha_archives.uid` 唯一，明细关联 `archive_id`。`GachaRepo` 管理本地档案；离线选档不会切换登录账号或赋予网络鉴权。空 UID 不创建档案。 |
| 成就 | `achievement_archives` 是独立命名档案，不要求绑定游戏 UID；记录按 `archive_id + ach_id` 保存。完成状态、未完成进度和时间分开存储。 |
| 背包 | `backpack_archives` 显式保存名称与 UID，同 UID 可有多个快照；`backpack_items` 按档案与本地实例 ID 保存装备和堆叠物品。 |
| 养成与周历 | schema 12 新增按项目和条目查找的两个索引。周历读取当前项目后，只按目标取轮换材料编号，保留备齐条目。多个系列混合的目标不参与高亮。 |
| 成就快速查找 | schema 11 仅增加非唯一索引 `idx_achievement_entries_lookup(archive_id, ach_id)`。单条勾选读取最新的物理行，保留已有重复记录。按档案顺序汇总继续走原索引。对外备份的数据格式仍为 schema 10。 |
| 离线角色快照 | schema 10 增加 `character_archives` 和 `character_archive_items`。同 UID 可有多份快照，子表主键为快照 ID 和角色 ID，外键级联删除。完整备份 v2 携带两表，旧备份还原不覆盖本机快照。 |
| 周期战绩 | `challenge_records` 按 `kind + uid + region + schedule_id` 隔离，保存原始单期 JSON。旧的三类历史表仍保留，无法确认归属的旧记录不自动分配给当前账号。 |
| 养成 | 项目、条目、材料需求与项目库存分别落库；背包材料只有经显式同步才进入项目库存。schema 8 保留编辑输入，schema 9 增加项目服务器时区。 |

偏好存储名为 `snap_hutao_prefs`，入口是 [PreferencesStore](../entry/src/main/ets/data/prefs/PreferencesStore.ets)。不要用“当前账号 UID”替代已经选中的祈愿、成就或背包档案身份。账号会话边界见 [账号请求归属](ACCOUNT_SESSION_OWNERSHIP_2026-10-05.md)。

周期列表的发布期与个人战绩是两类数据。幽境列表按照 Windows `HardChallengeView` 的规则，已知期次用 `HardChallengeSchedule.json` 的 `Begin/End` 展示完整区间；原始 API 时间窗口和存档字段保持原值，未知期次才回退战绩时间。不要通过固定加天数修改日期。

## 祈愿的逻辑记录与刷新

同一 UID 内，逻辑身份是 **普通祈愿或颂愿命名空间 + 精确十进制 `gachaId`**。两命名空间可存在相同 ID；ID 不转换为 JavaScript `number`，前导零按同一十进制值处理。查询池会合并 `301/400` 和活动颂愿子池，但记录中的原始池号保留；同 ID 的不同已知原始池号属于冲突。

[GachaItem.recordIndex/logicalRecords](../entry/src/main/ets/model/GachaItem.ets) 是共用读投影，[GachaRepo](../entry/src/main/ets/data/repo/GachaRepo.ets) 的全档、按池、计数、游标和分页都经此投影。兼容重复行只计一条；历史缺字段在副本中补齐，同已知物品 ID 的展示名称别名可以合并。不同物品 ID、原始池号、时间、数量、星级或期次等内容冲突会带记录 ID、冲突字段和数据库行号报错，导出也不会吞掉冲突。

读取时按数据库原始顺序直接建立去重索引。整次非空查询只定位一次 11 个列号，计数无需排序，分池明细只排序选定池。仍检查整份归档的同号冲突。这个投影不删除或改写 SQLite 原始行。首页、总览、历史、收藏、UIGF 导出和导入预览按逻辑记录条数统计，物品 `count` 保留为数量字段，不乘成抽数。历史列表的 100000 条上限作用于投影后的精确游标倒序结果；完整统计和导出不因列表上限截断。

设置中的档案管理按可见性读取。列表用数据库汇总逻辑条数，无需为每个档案创建明细对象。旧库存在异构重复记录时才读取对应档案核验。删除前再次核对所选档案与明细边界。首页有三个及以上档案时先读当前 UID，其他档案在翻到该页后计算，同一次浏览内返回已读页可以复用结果。成就卡翻页只改变浏览位置，点击仍进入保存的默认成就档案。

在线入口在 [GachaLogService](../entry/src/main/ets/service/GachaLogService.ets)：SToken 鉴权或手工祈愿 URL，归档以响应 UID 校验。普通接口每页 20 条，颂愿每页 5 条；增量水位涵盖已存的 `400` 等原始子池。网络类失败每页最多 3 次请求，鉴权和风控错误不按网络错误重试。重复页、交叠记录和写入前均再次核对身份。

[在线刷新](WISH_REFRESH.md)以一个完整的查询池为保存单位。增量模式在旧记录边界停止，避免把未完成分页的首条记录当作新的起点。全量模式先检查冲突，再通过事务替换已验证响应覆盖的区间，更早的历史保留。断网、取消或游标停滞时保留之前已完成的池，当前未完成池不写入。重新拉取可以接着原有边界补齐记录。用户确认的全量替换和删除档案仍会修改原始数据。

### 星级显示与统计

Windows [GachaStatisticsFactory](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/GachaLog/Factory/GachaStatisticsFactory.cs)按物品 ID 查表。鸿蒙的[星级读取](../entry/src/main/ets/service/WishRankService.ets)将常规祈愿和颂愿分开查找。仅已知且有差异的记录生成展示副本，副本另存档案原值。导出器拒绝显示副本和未知字段。首页保底、总览、明细、期次和洞察共用规则。档案冲突检测、刷新比对以及 UIGF 导出仍读取原始值。未知物品保留档案星级。收藏和期次详情以记录中的类型、星级与物品编号区分未收录的物品。没有名称时显示 `#编号`，不会把占位名写回档案。

[CI 脚本](../ci/wish_ranks.py)根据随包的角色、武器和颂愿元数据生成 `wish-ranks.bin`。表头为 `HTR1` 和两个小端 32 位计数，其后按两个分区分别存放小端 32 位 ID 与单字节星级。HAP 校验器逐字节复算。已有生效的游戏数据快照时改读当前表。未带索引的开发包也可从本地表恢复。见[星级回归](../tests/wish-ranks.cjs)。

出金间隔按精确记录 ID 计算。日期区间单独取档案中最早和最晚的有效日期，不改变记录顺序。只有对应期次的 UP 名单和身份信息可靠时才标记非 UP。集录祈愿缺少定轨信息时不推断失利。

[祈愿统计](../entry/src/main/ets/service/GachaStatisticsService.ets)在原始池号和时间范围内查找期次。活动颂愿只有在六位物品编号和当期名单都可确认时才判断 UP。未分类的五星可能已结束一个 UP 区间。保留其普通五星间隔，在下一个已确认 UP 处重新计数。包含未知结果的区间不进入 UP 均值，合并模式不绘制虚假的进度，账号分析中也不将其表示为零抽。常驻颂愿以四星作为主统计等级。

祈愿页隐藏时暂缓语言刷新。恢复时仅处理最新一次变更。未修改的普通档案可复用既有快照，超过 100,000 条的档案仅在当前可见的期次统计中临时共用完整读取结果。切换档案或确认导入后重新读取。见[祈愿页面回归](../tests/offline-gacha-access.cjs)。

## 文件入口与格式边界

| 格式 | 实际页面与服务入口 | 版本与范围 |
| --- | --- | --- |
| UIGF | 祈愿记录工具栏；`GachaLogViewModel.prepareImportFile/confirmImport`、`UigfService.buildExportJson` | 导入 v2.0–v2.4、v3.0、v4.0–v4.2；导出 v2.2–v2.4、v3.0、v4.0–v4.2，默认 v4.2。 |
| UIAF | 成就管理的文件与剪贴板导入、文件导出，入口为 `AchievementImportViewModel.importText` 和 `AchievementService.exportUiaf` | v1.1，写入选定成就档案。 |
| UIIF | 背包物品的导入预览、确认替换与导出；`BackpackViewModel` → `BackpackService` → `UIIFService` | v1.0，武器、圣遗物、材料、摆设。`UIIFService` 是纯 `UIIFCodec` 的导出别名。 |
| Windows 数据库 | 首次设置、未登录的「我的角色」和「设置 → 备份」共用 [WindowsImportPanel](../entry/src/main/ets/components/WindowsImportPanel.ets) | 选择单个完整的 Userdata.db 副本，逐档只读预览和确认。 |
| 应用完整备份 | 设置的备份/还原，见 `BackupService.buildBackupJson/restoreFromText` | 应用自有 JSON v2，兼容本应用旧 v1。 |

### 从 Windows 迁移

首次设置的导入面板挂在[首页窗口](../entry/src/main/ets/pages/Index.ets)中。转动屏幕、跨越 720vp 切换首页布局，或调节窗口使导入面板切换单双栏时，已选文件、档案预览和当前写入进度会保留。缩放不会代替用户确认。主动关闭面板、离开首页、隐藏页面、切换账号或角色、还原备份会使旧面板失效。再次打开需要重新选择文件。系统文件选择器临时覆盖窗口时保留本次请求。相关用例见[首次设置回归](../tests/first-use.cjs)。

先完全退出 Windows 版胡桃，在受信任的本机保存数据库的完整副本。若仍有未合并的 WAL，单独复制主文件可能缺少最新记录。数据库可能含有登录凭据，请妥善保管，不要上传到公共文件服务或作为问题附件。

- 从任一迁移入口选择数据库副本后，[只读入口](../entry/src/main/ets/data/db/WindowsDatabase.ets) 使用系统文件选择器的临时授权。按[华为的公共目录数据库方案](https://developer.huawei.com/consumer/cn/doc/harmonyos-faqs/faqs-local-database-management-63/)打开文件，不拷贝整库、不申请持久授权。仅检查 SQLite 文件头、指定的业务表和迁移记录，不查询用户、凭据和设置表。只读检查无法恢复未提供的 WAL。
- 支持 [Remastered ae39e13 迁移序列](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Core/Database/Schema/DatabaseMigrations.g.cs)的连续前 42 至 48 项，最后一项在 `20260710141127_RemoveUidInBeyondGachaItem` 和 `20261022144006_MakeBackpackEquippedAvatarIdNullable` 之间。不对原库做升级。上限为 512 MiB、1,024 个档案，每次预览最多读取 262,144 条记录。遇到不匹配的迁移历史，可在原应用导出对应交换文件。
- 点击档案加载预览。读取前后核对文件标识、大小、时间和 SQLite 变更计数，检查档案归属和行数。源文件在确认前已关闭。预览阶段取消会返回档案列表。祈愿会区分本地已有、可补齐和冲突记录。周期挑战按玩法、区服、UID 和期次检查重叠。确认时本机的相关记录变化会要求重新核对。
- 祈愿、成就、养成项目、背包、角色快照和周期战绩各用独立事务。写入时显示本批进度。最终提交开始前可取消或关闭面板，已写入本次事务的行一起回滚。在写入阶段使用面板内取消按钮会保留预览，可以重新确认。退出面板则需要重新选择文件。此前已经提交的其他档案保持不变。评分方案只执行一次偏好保存。预览期间本机数据库发生还原时需要重新核对。
- 祈愿和颂愿按国服 UID 补齐所有缺失记录，分别保留普通及颂愿编号空间、原始卡池、颂愿期次与服务器时间。Windows 的 64 位抽卡 ID 在 SQL 中转为文本，物品名称和星级从当前本地元数据按 ID 恢复。记录映射至本应用与 UIGF 4.2 共用的字段，Windows 内部主键和 `IsUp` 不作交换字段。遇到未知物品、物品类别重号或同编号内容冲突时停止该档案导入。对于历史迁移写入的 `QueryType = 0`，仅在记录表和原始卡池可以确认归属时兼容已知普通池和颂愿 1000、2000。原始池号不变，非零冲突仍拒绝。见[解码器](../entry/src/main/ets/service/WindowsArchiveDecoder.ets)及[合成库测试](../tests/windows-archive.cjs)。
- 成就写入新档案，同名追加序号。保留未完成进度、状态、秒级时间和公元 1 年的未知时间。现有档案、当前角色和登录状态保持原样。
- [养成项目](../entry/src/main/ets/data/repo/WindowsProjectRepo.ets)按项目单独复制，保留服务器时区、材料数量与备齐标记、库存和显式零值。支持角色与天赋、武器两种目标，按 Windows 的 `IsPromoting` 还原当前突破阶段。目标突破用鸿蒙编辑器的默认规则。输入不完整的旧条目保留基础等级与材料，预览标出数量，编辑时重新确认。项目仅有库存也可导入。每个项目最多 1,024 个目标，目标、材料和库存合计最多 262,144 行。库存写入失败时新项目及所有子行一起回滚。
- 第 43 项迁移起可导入[离线背包](../entry/src/main/ets/model/WindowsBackpack.ets)。原档案没有 UID，需手动填写国服 UID，仅存于鸿蒙本地档案。每次建立独立副本，不改变当前档案选择。按物品 ID 区分武器、圣遗物、材料、摆设。保留 64 位 GUID、锁定和标记状态，第 45 项起保留定向及待生效词条，第 46 项起区分装备归属未知、未装备和具体角色。缺少精炼词条 ID 时仅记录原始精炼索引。`refinementRank`、`definiteAppendPropIdList` 等扩展会随 UIIF 原始字段导出，其他工具可能忽略它们。待生效词条不参与当前评分。沿用 UIIF 的 16 MiB 和 50,000 项上限。
- [评分方案](../entry/src/main/ets/service/WindowsScoreService.ets)独立预览。第 44 项迁移开始支持背包评分的七项权重，第 47 项开始支持逐角色的推荐属性、内置预设与已保存方案选择。仅有未修改的预置默认方案时不显示入口。按方案 GUID 关联，同名方案可并存，已有本地选择优先。仅当本机尚无评分配置时沿用上游的启用方案。悬空关联和重复选择跳过，同标识但内容冲突时停止，暂不覆盖已有方案。保存仍受本应用 100 个方案上限约束。
- [角色快照](../entry/src/main/ets/components/CharacterArchivePanel.ets)按 UID 导入 Windows `avatar_infos.Info2` 中的角色详情。未保存详情的旧行不参与导入，同一份快照内重复角色的内容必须一致。每份最多 512 个角色、16 MiB，单个详情不超过 512 KiB。进入角色页 → 快照，可另存当前已同步完整的角色缓存，也可在未登录状态独立查看、筛选、评分、导出或删除快照。显示时间为本机保存时间。浏览快照不请求在线角色数据，也不替换当前账号的缓存。从快照建立养成目标时保留来源 UID，历史数据的 `sourceAt` 设为 0。单项缺失的天赋等级和突破阶段需手动确认，批量缺项则跳过整对。预览只计算本地材料，明确保存后才写入项目。退出快照后恢复当前账号页面。 快照列表支持 UID 子串、精确的 `#编号` 和来源筛选。筛选只用档案摘要。读取明细按批让出执行时间，关闭面板或重载会使旧读取、删除确认和未提交的本地保存失效。
- [周期战绩](../entry/src/main/ets/data/repo/WindowsChallengeRepo.ets)按玩法和国服 UID 分组，分别支持深境螺旋、幻想真境剧诗、幽境危战。按 UID 推导区服，核对期号和日期，只写入本机缺少的期次。原有战绩优先保留。来源未提供本地保存时间，使用 0 表示未知。每组上限 2,048 期、16 MiB，单期上限 512 KiB。进入对应页面选择「查看已导入战绩」，即使未登录也可按国服 UID 回看。退出回看后返回当前账号或登录引导。选择菜单只列出本地导入标记 `record_time = 0`、区服与 UID 相符的记录。选择期次时会再次检查标记。若用户以后在线刷新了同一期，它转入普通账号历史，不再由这个菜单打开。导入回看只提供本地详情和统计，不请求战绩、人气或战绩内的外部图片。账号洞察入口在回看期间隐藏。未标明归属的旧表不参加筛选。见[读取范围](../entry/src/main/ets/service/ChallengeArchiveService.ets)和[多账号测试](../tests/challenge-period-display.cjs)。

### UIGF

- [后台预检](../entry/src/main/ets/service/UigfImportJob.ets)在 TaskPool 完成读取、UTF-8 解码、所有 UID 的格式校验、时间规范化和重复检查。主线程按批接收预检结果，逐档对照本地数据。确认时复用这些结果，不重复解析文件。
- [预览后的导入](../entry/src/main/ets/data/repo/GachaRepo.ets)使用一份独立的 IMMEDIATE 事务，复核本机记录后每批最多写入 500 行。在最终提交开始前取消，或任何一批失败，都会回滚本次选择的全部 UID。进度包括核对过的已有行。导入成功数量以提交结果为准。同步写入入口仍供不带交互预览的调用使用。
- Windows 的[常规记录](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Model/InterChange/GachaLog/Hk4eItem.cs)和[颂愿记录](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Model/InterChange/GachaLog/Hk4eUGCItem.cs)可省略 `rank_type`。导入时先按 UID 和原始编号去重。仍缺星级的记录按分区和物品 ID 查询[本机图鉴](../entry/src/main/ets/service/WishItemCatalog.ets)。只补空缺的星级、名称和类别，保留原文件已有的显示文本。未知或有歧义的 ID、显式非法星级、查找时游戏数据版本变化都会阻止整个文件进入确认。已提供合法星级的文件不要求 ID 已在图鉴中收录。
- 默认仅追加早于各查询池本地最旧 ID 的记录。「补齐缺失记录」也可以补中间缺口。选择器支持按 UID 搜索和只看冲突。只筛选显示时勾选保持不变。取消勾选全部冲突时也包含搜索隐藏的冲突项，其他选择保留。空选择、未知 UID 和已选的冲突档案都不能写入。
- 导出只读取所选档案。完成编码后核对 UID、本机档案编号、原始行数和最大行号，防止在分批读取期间混入另一份档案。按块转换并定期检查取消。进入文件选择或目录保存前可停止，保留 UID 和版本选择。系统已接受的文件写入会继续完成。
- v2/v3 只能导出单 UID；v4.0/v4.1 不支持颂愿，v4.2 分为 `hk4e` 与 `hk4e_ugc`。仅有颂愿的 UID 仍写 `hk4e` 空列表供 Windows 选择。不能表示的版本、字段或 Windows 数值范围会明确拒绝导出。
- [UigfBounds](../entry/src/main/ets/model/UigfBounds.ets)：文件和直接文本均以 UTF-8 计算 32 MiB 上限、原始记录 262144 条、1024 个 UID、32 层嵌套、字段 4096 字符、后台传输 48 Mi 字符、等待 30 秒。原始行上限在去重前检查。解析前检查原神分区的重复键和整数字面量，避免 JSON 解析覆盖同名字段或把小数舍入成整数。
- 时间按文件时区换算为 UID 对应服务器时间。预览会显示来源应用、版本、导出时间和 UIGF 版本。旧版仅有导出时间文本时按文件原有钟点显示。导入只保存已支持的原神记录字段，不保存源导出器元信息、其他游戏分区或任意扩展。v4.2 的非单位颂愿 `count` 作为扩展保留，其他消费者可能忽略它。

- 切换到只支持单 UID 的旧格式时，原有多选会清空，单选保留。UIGF 在累计 4,096 行或文本量达到阈值时转为紧凑分块输出，继续检查卡池、顺序和字节上限。UIAF 达到 4,096 条也使用紧凑 JSON。

实现定位：[UigfCodec](../entry/src/main/ets/service/UigfCodec.ets)、[UigfExportCodec](../entry/src/main/ets/service/UigfExportCodec.ets)、[UigfService](../entry/src/main/ets/service/UigfService.ets)。历史协议对照见 [Windows 文件交换](FILE_INTEROP_2026-11-11.md) 与 [后台预检设计](UIGF_BACKGROUND_AND_VERSIONS_2026-10-05.md)。

### UIAF 与 UIIF

手动勾选前后都在同一事务中按档案和成就编号读取最新记录，保留已有进度和更早的重复行。提交后，列表按实际记录更新可见行、分类和奖励。选择变化、版本冲突或失败时重新读档，不自动重放点击。

UIAF 的 [UiafCodec](../entry/src/main/ets/model/AchievementData.ets) 保留成就 ID、`current`、`status` 和秒级时间，包括未知成就 ID、未完成记录及未知时间哨兵。`status` 为 2/3 才算完成，汇总只统计当前元数据中的成就。Lazy 保留已有 ID，Aggressive 更新同 ID 并保留其他记录，Overwrite 替换选中档案且页面二次确认。文件和剪贴板均按 UTF-8 字节数限制为 32 MiB。重复的结构字段、重复成就 ID、非整数字面量和未知版本在确认前拒绝。

[解析任务](../entry/src/main/ets/data/taskpool/UiafImportWorker.ets)只处理文件文本，返回精简的来源信息、记录数和每行四个数值字段。档案 ID 来自本机。[导入预览](../entry/src/main/ets/components/UiafImportPanel.ets)对照 Windows 的 [AchievementImportDialog](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Dialog/AchievementImportDialog.xaml)，展示来源应用及版本、导出时间、UIAF 版本、目标档案和记录数。鸿蒙版默认选「仅新增」。切换策略时共用一次差异计算，显示增删改数量、已完成退回未完成的数量和导入后页面完成数。图鉴未收录的 ID 单独计数，照常参与合并与导出。

文件和剪贴板导入都先显示预览，关闭预览不会写入。积极合并涉及更新已有进度，或选择覆盖档案时，页面会再次确认。详情、预览和导出用关联查询核对档案编号、名称、创建时间，空档案也能导出。还原、替换或离开档案后，原来的选择器和确认操作失效。

确认后，[AchievementRepo](../entry/src/main/ets/data/repo/AchievementRepo.ets) 在独立的 `IMMEDIATE` 事务中核对档案及预览结果。覆盖时核对整个档案，合并时只核对文件涉及的 ID。每批最多处理 500 条输入，所有批次共用一次提交。积极合并只更新同一编号的最后一条本地记录。进入最终提交前可取消，回滚完成后窗口才关闭。详见[成就导入](ACHIEVEMENT_BROWSING.md#uiaf-导入进度)。

UIIF 的 [UIIFCodec](../entry/src/main/ets/model/UIIFCodec.ets) 使用原始 JSON 切片保留未知字段和超出安全整数的扩展数字，不能改成整体 `JSON.parse` 后再 stringify。相同物品 ID 的装备保留为独立实例；无 GUID 的装备不做智能合并。文件存在 UID 扩展时必须匹配目标档案，缺少 GUID、锁定或标记时维持未知。导入是显式快照替换，单事务失败回滚；限制为 16 MiB、50000 项、64 层嵌套。应用侧实例 ID、分类及评分不冒充 UIIF 标准字段。详见 [离线背包档案](BACKPACK_OFFLINE_ARCHIVES_2026-10-05.md) 与 [圣遗物评分](BACKPACK_SCORING_2026-10-05.md)。 导出按顺序读取原始 JSON 片段，后台校验和编码，完成前复核档案版本。背包界面可按完整实例编号或穿戴角色筛选，并能从装备详情查看同一角色的其他装备。

#### 手动录入武器精炼

在「背包物品 → 手动添加 → 武器」选择「未提供」或精炼 1 至 5 阶。未提供时不记录精炼。选了具体阶数后，可选填真实的精炼词条 ID。取消后在同一档案重新打开，保留草稿。保存成功、切换或新建档案、恢复备份时清空物品输入，防止将上一份档案的装备录入新档案。

[UIIFCodec.manual](../entry/src/main/ets/model/UIIFCodec.ets) 在保存时把一至五阶转成从 0 到 4 的索引。填写词条 ID 时写入标准 `affixMap`。只知道阶数时写入本应用已支持的 `refinementRank` 扩展，不产生虚构的词条 ID。其他工具可能忽略扩展，跨工具交换时建议提供真实 ID。若文件同时含有两者，显示与排序以标准字段为准。

[背包回归](../tests/backpack.cjs)覆盖逐阶往返、缺值、非法索引、同编号武器的独立实例和跨档草稿。设备复测时，录入一件五阶武器并重新打开详情，核对精炼显示。另用两份测试档案验证取消和切换时的输入状态。

### 养成选择和保存

[养成页面](../entry/src/main/ets/pages/CultivationPage.ets)可按角色、武器的当前名称、中文原名或编号查找。筛选与「只看已选」仅影响候选列表。编辑时带入全部勾选项，包含筛选隐藏的角色。候选列表优先读当前账号和 UID 的本机资料，更新失败仍可选择。已核实的空名单会清空旧角色。通过[本机角色](CHARACTER_AND_INVENTORY.md#用已有角色资料规划)生成草稿时会重新核对整批进度，未绑定 UID 时从图鉴按 1 级开始规划。偏好按 UID 或离线范围保存勾选，旧版完整候选行仍可读取，下次选择只写必要字段。

「同时规划已装备的武器」默认关闭。开启后会复核角色和武器的对应关系。若明确选中的一组资料不完整，整批保持未保存。角色页的批量入口仍可跳过不完整的组合，预览会显示跳过数量。编辑器按角色分组，已装备的武器和所属角色在同一组，每次预览和保存处理整批。仅查看历史快照时不主动刷新。图鉴里独立选择、没有持有者的武器不能同步在线装备进度。

| 保存方式 | 相同编号的条目如何处理 |
| --- | --- |
| 跳过已有条目 | 已有条目原样保留。同批重复目标只写入首个仍需材料的条目。 |
| 覆盖已有条目 | 依照 [Windows 的物品编号规则](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/Cultivation/CultivationService.cs#L189-L238)合并同编号条目，以最后一项为准。已达目标时移除同编号的旧条目。确认前列明更新和移除数量。 |
| 另存为新条目 | 每份有材料需求的目标单独保存。两名角色使用同款武器且需要保留各自进度时选此项。 |
| 编辑已有目标或同步已有计划 | 按条目编号和原始输入核对，保留条目身份。数量不变的材料沿用备齐标记，其他同款目标不受影响。 |

[保存事务](../entry/src/main/ets/data/repo/CultivationRepo.ets)复核项目名称、创建时间和时区。覆盖确认还检查目标条目、材料和勾选状态。任何一项在确认期间发生变化都需要重新核对。目标变更不改项目库存。全新项目的目标全部达成时不创建空项目。

### 跨 90 级的旧目标与树脂估算

跨过 90 级时，先计算抵达 90 级的经验书和摩拉，再计算更高等级的命星。旧项目只有存在疑似遗漏的角色目标时才显示「补算升级材料」。[补算预览](../entry/src/main/ets/components/CultivationRepairPanel.ets)覆盖当前项目全部目标，不受搜索范围影响。输入、天赋或其他材料对不上时跳过。仅在确认后补入缺少的经验书，并按每本 4,000 摩拉补足费用。增加了需求的摩拉行需重新勾选。原输入、库存、装备关联和其他材料不变。旧目标不会在启动时自动改写。

[树脂面板](../entry/src/main/ets/components/CultivationResinPanel.ets)按材料缺口估算。[经验书](CHARACTER_AND_INVENTORY.md#经验书缺口)先抵扣同种需求，再将多出的经验分配给剩余需求，材料页与启示之花使用同一结果。不同系列的天赋、武器素材分别取整计算场次，再计入副产摩拉。世界首领和周常首领按类别估计，模型无法判断不同材料能否同一场掉落。图鉴未提供可靠品质时，列表与统计共用背包参考资料。仍无法分类的材料保留编号及缺口，并标明树脂估算不完整。切换世界等级 5–9 仅按当前缺口更新预计场次、树脂、脆弱树脂和自然恢复天数。

### 养成库存的材料导入

7.2 参考表覆盖 523 种库存材料和 247 条三合一配方。可在未添加养成目标时提前录入材料。同步背包前预览新增、变更、保留和明确为零的项目，确认后只写入所选养成项目。生成依据见[材料参考表](../entry/src/main/ets/model/InventoryMaterialReference.ets)和[生成脚本](../scripts/generate-inventory-material-reference.cjs)。

背包页通过 [UIIF 后台任务](../entry/src/main/ets/data/taskpool/UiifImportWorker.ets)预检。预览期间只保留文件头、原始物品片段和四类计数，界面只接收摘要。确认后分段检查原始字段和实例，再在同一事务内核对档案身份与版本、清空旧物品并按最多 500 项写入。页面离开、切换档案或取消预览都会废弃当前任务。空列表会明确提示清空整个背包档案。

项目库存支持 UIIF v1.0，以及 `{"materials":[{"itemId":104003,"count":20}]}` 形式的轻量 JSON。选择文件后，[库存解析任务](../entry/src/main/ets/data/taskpool/InventoryFileWorker.ets)在 TaskPool 内检查文件，向界面返回来源和数量。UIIF 中的装备和摆设不参与库存合并。文件上限 16 MiB、50,000 项。轻量格式只接受非负整数数量和正整数编号，UIIF 材料另支持十进制数字字符串。重复字段、重复材料、多种物品分支混用或没有材料时均拒绝写入。

确认前显示目标项目、来源、文件声明的 UID 及各类数量。明确的 0 保留为已知零值，未提供的材料沿用本机数量。确认后在同一事务中复核项目名称、创建时间、时区以及本次涉及的材料原值，再按每批最多 500 项合并。与项目库存文件不同，背包页的 UIIF 导入会替换本次确认的整份档案。从背包页或养成页同步时，只解析材料行。合并保留明确的零数量，只写入出现的材料。替换对齐 Windows，只保留可用于养成且数量为正的材料。两处都先展示增删改数量，确认后在同一事务中核对来源档案版本、目标项目身份和受影响的库存原值。替换前检查整个目标库存，合并允许其他项目或无关材料独立更新。

背包单项编辑保留其他行和原有顺序，新增或改量时重新核对合成文件的 UTF-8 字节总量。

## 完整备份与恢复

[BackupSnapshot](../entry/src/main/ets/model/BackupSnapshot.ets) 的 v2 文件包含 `schemaVersion`、白名单业务表、可迁移偏好和独立的 `credentials` 段。它读取物理业务行，保留祈愿原始重复行、背包实例与原始 JSON、未归属旧历史等；不会以 UI 读投影替代备份。凭据段是明文 Cookie，文件应按账号凭据保管。下载资源、本地背景媒体、设备身份、签名材料和后台任务运行库不在此 JSON 内。

恢复先验证格式、完整表清单、字段、引用关系和凭据归属；比本地更新的 schema 会拒绝。随后排空旧账号请求，重映射本地账号 ID，暂存新凭据，并在数据库事务中替换业务行。偏好和安全存储通过恢复日志补偿，不宣称跨存储介质的原生原子事务。中断或提交状态不确定时保留日志，由启动阶段 `recoverInterruptedRestore()` 在恢复会话前处理；不要清库绕过它。

v1 只恢复其实际包含的旧数据域；旧 schema 没有背包段时保留当前背包数据。较新的养成编辑字段、项目时区按 schema 验证。恢复成功后重新加载本地会话，页面提示重启。系统 `EntryBackupAbility` 是独立的系统备份扩展，其恢复回调只重置后台工作与桌面卡片快照，不能替代上述文件恢复流程。协议细节见 [备份格式](BACKUP_FORMAT.md) 和 [后台与恢复集成](BACKGROUND_SETTINGS_INTEGRATION_2026-10-05.md)。

## 游戏元数据与图标更新

[下载目录与资源验证](DOWNLOAD_LIBRARY.md)说明共享目录、离线原图和缓存。完整业务备份始终经过系统文件选择器。普通导出的专属位置开关只适用于 UIAF、UIGF 和 UIIF。

应用内置 `rawfile/metadata/` 和 `rawfile/icons/` 提供离线基线。原始读取入口为 [GameDataService](../entry/src/main/ets/service/GameDataService.ets)；显示文本经 `LocalizedGameDataService` 按 ID/匹配键覆盖，保留原始数值、图标和关联关系。不要让页面直接读取旧的逐文件下载目录或偏好版本号来判断“完整更新”。

设置页通过 [GameDataUpdater](../entry/src/main/ets/data/remote/GameDataUpdater.ets) 更新游戏数据。默认 `manifest-hutao.json` 来源为受信任数据仓 `aichi-chishan/snap-hutao-data`，频道 `hutao-cn`。每次操作把分支解析为固定 commit。启动遇到含图片的完整包只检查清单，不再提示已证实不兼容的同版本资源包。手动更新先校验必要角色覆盖，合格后复用或下载其余元数据与图标，检查路径、字节、SHA-256、JSON/PNG 结构及关联关系后再发布。v1 兼容无发布方散列的清单；本地校验收据不等于发布方签名。

完整收据可以包含本机写入的 `selectedSource`。更新器只从这个来源上次提交的快照读取候选文件。新清单明确给出匹配的大小和 SHA-256，且本地字节再次通过哈希检查时，才可省去相应文件请求。具体限制见[下载与快照](DOWNLOAD_LIBRARY.md#原图与游戏更新)。

落盘根为 `filesDir/gamedata/cohort-v1/`。独立 `staging/{id}` → `snapshots/{id}`，通过 `active.json` / `active.previous.json` 选择完整快照。启动校验后，**本进程固定使用同一组数据**；更新、回滚或恢复内置都安排下次启动生效，不在运行中混换图鉴、计算表和图标。更新失败/取消不发布部分数据；恢复内置只调整选择指针，不递归删除资源。当前限制为 4 MiB 清单、`locale_*` 语言包 16 MiB、其他单文件 8 MiB、整组 512 MiB、最多 4 个下载任务；其他约束见 [快照更新设计](GAME_DATA_COHORT_RECONSTRUCTION_2026-10-05.md)。

[MetaIcon](../entry/src/main/ets/components/MetaIcon.ets) 对普通图标名优先读取当前快照，再把随包 rawfile 提取到 `cacheDir/rawicons/{随包图片指纹}/{Category}/`；显式 URL/file URI 直接显示。有预览图的较大图标可按 HAP 中的索引获取同版本原图。缺少随包图标时，只有启用 `remoteFallback` 才调用静态 CDN 后备，缓存于 `cacheDir/remote/{Category}/`。角色立绘等页面也可显式使用 `StandardIconService`。`ResourcePackService` 保留兼容后备代码，旧资源包管理入口已退役；这些静态素材与已移除的云账号功能无关。

祈愿历史和倒计时共用 [WishBannerImage](../entry/src/main/ets/components/WishBannerImage.ets)。进入可见区才请求图片，横幅服务最多同时处理四个任务。缓存文件名由完整 URL 的 SHA-256 和图片后缀生成，存放在 `cacheDir/remoteimg`。解码失败时先复核缓存，最多自动修复一次。修复用的临时文件通过解码检查后才替换缓存，清空缓存会使排队和在途任务过期。设置中的“清理重复图片”只比较有随包对应文件的 CDN 图标，按字节核实且文件身份不变才移除下载副本。

数据生产仓在工作区的独立 `snap-hutao-data/`：`fetch-assets.py` 更新该仓素材与映射，`gen-manifest.ps1` 扫描 metadata/icons 生成清单，发布前调整 `channelVersion`。APP 包内基线与远端数据仓是两套交付物，修改数据仓不会自动改写 APP 资源目录。语言与技能文本的生成、匹配和回退见 [本地化游戏数据](LOCALIZED_GAME_DATA_2026-11-11.md)。

## 本地 AI 会话统计

账号洞察的自定义服务工作区按当前会话统计。消息数对应本地保留的消息，内容数包含非空正文、可见推理摘要、工具请求、已产生的工具结果和用量记录。鸿蒙将相邻的流式片段合并进同一条消息。工具审批完成或重生成后重新统计，不把已替换的回答算入当前会话。复制对话只输出作者与正文。统计值用于查看当前记录，无法代替提供方账单。

仅官方 Chat Completions 流式入口请求 [include_usage](https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create)。[OpenAI 缓存计数](https://developers.openai.com/api/docs/guides/prompt-caching)和输出中的推理计数按明细展示。优先采用服务端报告的总量，缺少时以输入加输出计算。Anthropic 的输入量按[缓存字段定义](https://platform.claude.com/docs/en/build-with-claude/prompt-caching)合并普通输入、缓存写入和读取，[流式累计值](https://platform.claude.com/docs/en/build-with-claude/streaming)用最后一次有效报告。没有用量报告的会话以破折号表示。历史记录只使用已有字段，无法补回过去未保存的用量。

## 回归定位

- 祈愿：`gacha-logical-records`、`uigf-background`、`uigf-selective-import`、`offline-gacha-access`。
- 成就/背包：`achievement-page`、`uiaf.test.mjs`、`backpack`、`backpack-scoring`。
- 备份：`backup-roundtrip`、`backup-sqlite`；元数据：`game-metadata-localization` 与快照更新专项测试。
- 周期原始字段/展示期：`challenge-period-display`、`scripts/test-challenge-regressions.cjs`。新周期样例使用截图观测值、上游模型字段和真实包内元数据重建，不冒充已抓取的完整账号响应。

执行方式与全量检查入口见 [测试说明](TESTING.md)。
