# 应用语言覆盖

设置 → 外观 → 语言提供 Windows 的 15 个语言选项。2026-12-14 复核时，基础目录和每个语言目录均有 1030 个原生字符串键。保留既有翻译，在各语言的 `common_strings.json` 补齐基础目录中单独定义的常用操作、页面标题、表单和设置说明。自定义验证地址说明对照 [Remastered ae39e13 的语言资源](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/tree/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Resource/Localization)。

[语言回归](../tests/help-documentation-localization.cjs) 汇总每个 `element/` 下的全部原生字符串，核对键集合、重复、空值、格式参数与模板占位符。资源完整性不代表每处界面文字都已接入多语言，页面中的中文直写和多语言排版仍需继续核对。目录命名参见 [鸿蒙资源限定词](https://developer.huawei.com/consumer/en/doc/harmonyos-guides/resource-categories-and-access/)。

| 位置 | 已接入 |
| --- | --- |
| 应用壳 | 手机底部页签、宽屏侧栏分组和导航项、主页问候、快捷入口标题及摘要 |
| 设置 | 分组目录、语言与主题、材质、星期、祈愿开关、备份及清空确认、游戏数据和媒体缓存操作 |
| 角色和记录 | `character_and_record_labels.json` 含 76 个键。来自 Remastered 的 63 个键覆盖战斗属性、养成和导出菜单、图鉴与挑战记录等，另补移动速度、当前生命值和界面操作等 13 个键。排序仍持久化原编号，自定义评分方案名称按输入显示 |
| 授权粘贴 | 系统粘贴失败提示、手动祈愿链接和导入前的隐私提醒共 6 个键。系统粘贴控件显示随系统语言变化的按钮文字 |
| 祈愿交换 | 20 个 UIGF 预览、图鉴补全星级数量、版本选择、多档案选择和导出提示键。来源应用与时间共用成就导入的资源，日语版协议名修正为 UIGF |
| 成就页 | 分类、搜索、档案、筛选、行菜单、完成度、无障碍标签和操作提示等 42 个键。页面直接展示的固定文案接入语言资源，成就名称和描述由游戏元数据提供。底层文件和数据库错误详情沿用原消息 |
| 成就导入 | UIAF 来源与导出时间、导入模式、三种策略的增删改预览、图鉴外记录和完成数、覆盖范围，共 27 个键 |
| 图鉴 | 补充角色资料、武器类型、精炼、怪物、键盘提示和结果状态等 39 个键。采用 16 项上游术语，修正英语所属标签和泰语怪物筛选提示。抗性和战斗数值共用角色属性译文，原始筛选值及导出标识保持不变 |
| 实时便笺 | 历练点详情、长效点数、重置提示和奖励状态增加 9 个键，复用已有的完成和未知状态。补齐俄语的可领取与禁止领取文案。首页与便笺卡片、计时、委托、工具栏和通知设置另有 60 个键，其中 35 个参考 Windows 译文。日语周本折扣显示本周已使用次数 |
| 活动时间 | 首页和活动日历的开始、进行中、结束、剩余时间和今日活动、紊乱爆发期剩余时间共 15 个键。精确到分钟的短倒计时沿用公告资源 |
| 游戏公告 | 首页与列表复用活动起止倒计时、兑换码、保留结果和空状态，另有正文与原文操作、区服和复制提示，共 21 个键 |
| 背包浏览 | 分类、料理类型与品质、装备部位与状态、多条件排序、搜索及档案入口共 67 个键。其中 42 个沿用 Windows 的分类与筛选等术语。档案和筛选仍使用原始编号 |
| 背包交换 | UIIF 文件来源、预览和空文件覆盖提示、导入与导出结果共 6 个新键。物品计数沿用 Windows 迁移的资源 |
| 养成库存 | 导入预览、合并、背包同步、替换范围与清空确认等 19 个键 |
| 下载目录 | 26 个键覆盖旧文件扫描与确认、应用占用、程序、数据和缓存分类、应用专属目录、离线原图、按需缓存、暂停与继续、校验和整包提示、公开导出和文件可见性提醒。三个实际子目录使用固定名称，切换界面语言不会产生重复目录 |
| 本机备份 | 还原范围、空类别提醒、文件限制、成功和中断恢复提示，共 8 个键 |
| 角色名片 | 5 个天赋详情键覆盖标题、倍率等级、特殊效果、未知等级和无参数。参数名称和数值取当前语言的技能表 |
| 角色快照 | 离线浏览、来源和数量、返回、保存和删除等 16 个键 |
| Windows 数据迁移 | 文件选择、隐私提示、逐档预览和确认、结果和错误说明，含养成目标、库存、旧计划、离线背包、待生效词条、战绩补齐和评分方案提示，共 42 个键 |
| 应用更新 | 首页更新提示、发布说明、检查状态、发布通道、跳过版本及手动检查入口 |
| 版本变更与媒体 | 在首轮 442 键的基础上，`revision_media_strings.json` 补充提交、文件树、比较状态、补丁上限和图片缓存清理、视频列表及壁纸目录设置，共 42 个键。`revision_build_strings.json` 提供上次启动构建的两条比较文案，`revision_source_strings.json` 提供完整差异与文件预览的 9 个键。桌面卡另有 9 个展示和操作键 |
| 账号洞察与 AI | 洞察标题、空状态、匿名 JSON 复制、会话工具栏、消息复制、数据使用说明、工具审批、模型配置表单与会话统计 |
| 帮助 | 应用语言选择与原有离线本地化目录 |
| 祈愿摘要 | 保底标签、记录空状态与池级新增、重复和重试，共 8 个键 |
| 祈愿、图鉴、成就、角色、挑战与公告 | 已有对应 Windows 文案的标题、主要操作、筛选项及部分无障碍描述 |

七类祈愿池的 `ui_gacha_pool_*` 标题沿用 Windows `ServiceGachaLogFactory*WishName` 资源。 [Windows 池标题接线](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/3b7475ed3eca4aedf9cb81d94741bfbe6fa189f5/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/GachaLog/Factory/TypedWishSummaryBuilderContext.cs#L55-L87)

页面接线时可将 `$r('app.string.…')` 传给 `PageHeader.title`。页面标题可用 `page_title_login`、`page_title_setting`、`page_title_gacha`、`page_title_note` 和相应的 `ui_nav_*` 键。共享操作可用 `common_refresh`、`common_confirm`、`common_cancel`、`ui_action_import`、`ui_action_export`、`ui_action_save`。

选择具体语言时，鸿蒙按应用语言加载资源。选择跟随系统会清除应用覆盖，鸿蒙在下次冷启动采用系统语言。 [设置应用偏好语言](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-i18n/)

`AppLocaleService.apiLanguageCode()` 提供与 Windows `LocaleNames` 一致的米哈游语言码。Windows 国服 `luna/info` 与 `luna/home` 在查询参数中携带此语言码，`GetCurrentLocaleAsync` 向网页报告该值。 [Windows 语言码](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/3b7475ed3eca4aedf9cb81d94741bfbe6fa189f5/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Service/LocaleNames.cs#L52-L74) · [签到端点](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/3b7475ed3eca4aedf9cb81d94741bfbe6fa189f5/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/ApiEndpoints.csv#L69-L74)
