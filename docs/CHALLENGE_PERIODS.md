# 周期挑战的离线回看

深境螺旋、幻想真境剧诗和幽境危战共用[期次列表](../entry/src/main/ets/components/ChallengePeriodRail.ets)。已登录的角色可浏览已发布期次。有战绩时优先选中最近一期有效记录。「查看已导入战绩」只列出所选玩法、国服区服和 UID 下标记为导入的有效记录。浏览导入记录不用登录，也不会更新原始战绩。

## 显示日期

Windows 的 `SpiralAbyssView`、`RoleCombatView` 和 `HardChallengeView` 使用日程表中的完整发布区间。鸿蒙的 [ChallengePeriod.merge](../entry/src/main/ets/model/ChallengePeriod.ets) 在各玩法内按期号匹配对应日程，以国服时间显示。深渊概览和期次列表采用同一期的日期。

| 玩法 | 本地日程表 | 日期字段 |
| --- | --- | --- |
| 深境螺旋 | [TowerSchedule.json](../entry/src/main/resources/rawfile/metadata/TowerSchedule.json) | `Open`、`Close` |
| 幻想真境剧诗 | [RoleCombatSchedule.json](../entry/src/main/resources/rawfile/metadata/RoleCombatSchedule.json) | `Begin`、`End` |
| 幽境危战 | [HardChallengeSchedule.json](../entry/src/main/resources/rawfile/metadata/HardChallengeSchedule.json) | `Begin`、`End` |

日程必须有完整、有效且递增的起止时间。匹配成功后，即使战绩只覆盖其中几天或缺少一端，也整段采用发布区间。日程缺失、无效或与同编号的有效战绩完全错开时，保留战绩自身的时间。不会拼接两种来源的日期，也不会用相邻期次推算。发布日程只影响展示，数据库时间、原始 JSON 和战斗时间保持不变。

## 命座与列表更新

[幽境危战](../entry/src/main/ets/model/HardChallenge.ets) 的出战队伍按 `rank` 显示命座。明确记录的零命显示 0。缺失、布尔值、空白、小数和超出 0 至 6 的值保留为未知，头像上隐藏命座数字。单人和联机采用相同规则。

[期次行数据源](../entry/src/main/ets/components/ChallengePeriodRows.ets) 按期号建立位置索引。首次打开时定位到选中期附近，切换选中项时只通知原选中行和新选中行。列表按需创建行，日期文本在首次显示时生成。回收的行可重新绑定到其他期次或同编号的新档案，旧点击事件失效，日期和选中状态取自新的绑定。同一期的标题、日期或成绩变化后，对应行会更新。

## 大档案读取

[历史仓库](../entry/src/main/ets/data/repo/ChallengeArchiveRepo.ets)一次请求打开一个按期号倒序的游标，明确选择列表所需列。仅深渊需要总星数。每行原文由[档案服务](../entry/src/main/ets/service/ChallengeArchiveService.ets)当场解析，视图模型提取该玩法的摘要。列表不保留全档原文，完整队伍和战斗细节仍从选中期次读取。单期损坏不影响较早的有效战绩。

达到 24 行、131,072 个字符串代码单元或约 8 毫秒中的任一条件后，在下一条原文读取前让出执行权，再检查当前请求与档案是否仍有效。检查失败时丢弃部分列表。正常结束、过期和异常均关闭游标。剧诗和幽境的洞察图表共用分批读取逻辑，只取期号、开始时间、当行战绩三列。单个 JSON 的解析仍是同步操作，不能把 8 毫秒当作帧耗时上限。

[历史流式读取回归](../tests/challenge-history-stream.cjs)使用内存 SQLite 和可控时钟，对每一种挑战分别检查 2,048 期有效数据、损坏记录、其他区服、混合来源、列查找次数、分批取消和异常时游标关闭。

## 验收

[回归用例](../tests/challenge-period-display.cjs) 使用合成战绩和内存 SQLite，覆盖三套日程、缺失与错期、单人和联机命座、切换档案、原始记录不变以及 2,048 期列表的日期计算与通知次数。设备验收还需检查手机和宽屏切换、长标题、当前期定位、滚动位置及连续选择时详情和选中标记是否一致。
