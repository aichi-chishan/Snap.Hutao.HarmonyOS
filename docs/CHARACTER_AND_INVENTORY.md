# 角色导出与养成库存

## 我的角色

在「我的角色」的导出菜单，可以复制当前角色，也可以按列表中的筛选和排序复制所有可见角色。批量复制前会检查每一项是否有详情。若有缺项，剪贴板保留原文。

武器详情与导出共用 [CharacterWeaponService](../entry/src/main/ets/service/CharacterWeaponService.ets)。战绩和离线快照记录的属性优先，包括零值。属性缺失时，只有武器编号、等级、突破阶段和本地资料相符才使用成长曲线。每个补算值旁都会标明「按本地成长曲线计算」。没有可靠的突破阶段时不按等级猜测，也不回写原记录。

例如，随包资料中的风鹰剑在 20 级突破前后，基础攻击力分别为 133 和 164。若记录已有主属性，导出保留原值，只对缺失的副属性进行核算。副属性的数字编号与战绩枚举名按确切对应关系识别，例如 `30` 与 `FIGHT_PROP_PHYSICAL_ADD_HURT`。

当前语言的角色名称按编号和原名核对，自定义名称保留原文。套装名称与角色详情共用[本地圣遗物资料](../entry/src/main/ets/service/CharacterRelicDisplay.ets)，可以识别已收录的套装效果编号。物品编号与套装冲突时保留记录中的名称。对应用例见[角色圣遗物](../tests/character-relic-display.cjs)。

[CharacterExportService](../entry/src/main/ets/service/CharacterExportService.ets) 在一次导出中复用武器目录和属性名称，按角色应用评分方案。切换资料、语言、评分或离开页面后，仍在准备的旧请求不会写入剪贴板。离线快照独立于在线账号会话。

相关回归见 [武器与文本](../tests/character-accuracy.cjs)、[角色资料归属](../tests/character-loading.cjs) 和 [导出菜单](../tests/character-page-actions.cjs)。设备验收时可分别用简体中文和英文打开同一快照，检查推算标记、筛选结果顺序、复制失败提示，以及连续切换资料后的剪贴板内容。
