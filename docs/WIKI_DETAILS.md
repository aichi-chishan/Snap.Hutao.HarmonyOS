# 图鉴装扮和说明文字

## 角色装扮

打开「角色资料 → 胡桃 → 立绘」。默认装扮下方显示「折梅留芳」和说明。选「宿雪桃红」后，名称和说明一起切换。换成英文时应保留当前装扮，显示 Cherries Snow-Laden。选回默认款再横滑到其他角色，核对新角色的默认装扮。只有一套的角色也显示资料，缺少皮肤图时显示「暂无立绘」并保留文字。

[角色资料页](../entry/src/main/ets/pages/WikiAvatarPage.ets) 的 `splashCard` 在立绘下读取当前装扮。切换语言按装扮 ID 恢复选择。名称和说明沿用随包或已验证快照的本地化数据，读取文字无需下载立绘。交互回归见[图鉴选择与切换](../tests/wiki-route-ownership.cjs)。

## 武器精炼和怪物引文

- 「武器资料 → 护摩之杖」精炼 1 的 20%、0.8%、1% 应突出显示。切到精炼 5 时应变为 40%、1.6%、1.8%。生命值低于 50% 的条件保持普通字重。
- 「怪物资料 → 深罪浸礼者」的笔记引文使用斜体，首段和末尾出处保持正体。切换简中、英文和深浅主题，核对换行、英文单词间空格和数字可读性。

[WikiMetaService](../entry/src/main/ets/service/WikiMetaService.ets) 保留原有纯文本供其他功能使用。仅在展示当前说明时解析游戏数据中的 `<color=#99FFFFFF>` 和 `<i>`，片段拼接结果必须与清洗后的全文一致。未知、残缺、嵌套或过长的标记回退到纯文本。[WikiDetailText](../entry/src/main/ets/components/WikiDetailText.ets) 使用主题资源色和原生文字片段。随包中英文样例和异常输入见[图鉴数据回归](../tests/wiki-monster-drops.cjs)。
