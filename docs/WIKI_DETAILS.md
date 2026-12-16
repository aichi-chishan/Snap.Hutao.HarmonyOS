# 图鉴装扮和说明文字

## 目录和详情的加载时机

手机上筛选角色、武器或怪物后，目录会保留选中项。点开条目时才开始读取详情。内容区宽度达到 840 vp 后，右栏直接显示选中的资料。从日历或祈愿记录打开指定角色、武器时，窄屏也直接进入详情。编号无效时不会改开第一项。

[详情加载](../entry/src/main/ets/components/WikiDetailLoad.ets)在同一帧内只启动最后一次选择的曲线、角色技能和名片读取。返回目录或窗口暂时不可见时，已经发出的请求可以完成。重新显示同一条目时使用这次结果。换条目、替换语言资料或退出页面会丢弃旧结果。武器大图加载期间先显示普通图标的预览，只有大图缺失或解码失败才为占位图请求原图。

复验时在窄屏连续筛选，停在目录并确认没有详情读取。展开到 840 vp，再缩回 839 vp，核对选中项。打开同一条目后快速切换两次，再回到最初的条目，检查等级数值、技能和名片是否对应当前选择。可对照[三页选择与读取次数](../tests/wiki-route-ownership.cjs)及[武器大图回退](../tests/wiki-weapon-art.cjs)。Windows 参考为 `ae39e13cf` 的 [WikiWeaponPage](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/View/Page/WikiWeaponPage.xaml#L278-L305) 和 [CachedImage](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/UI/Xaml/Control/Image/CachedImage.cs#L106-L151)。

## 角色资料的组合筛选

在英文界面的角色搜索框输入或粘贴 `Kamisato Ayaka Sword`，按搜索键后只应显示神里绫华。输入 `5 Stars Pyro` 可查看五星火元素角色。可连续输入多个完整名称，或混用中文原名和当前语言的筛选词。同类条件取并集，不同类条件取交集，最多选择五项。

[角色筛选](../entry/src/main/ets/service/WikiAvatarFilter.ets)随图鉴目录建立词组索引。匹配时忽略大小写和重复空白，优先识别最长的完整名称。末尾的 `Kamisato A` 仍可编辑，选候选项或按搜索键才提交。无法识别的单词仍按名称片段搜索。切换语言后，已选角色按编号保留。

复验时可在输入法组词期间按退格，确认已选条件保持不变。输入框清空后再按退格，应选中最后一个条件。相关用例见[词组匹配](../tests/wiki-avatar-filter.cjs)和[输入、切换与列表刷新](../tests/wiki-route-ownership.cjs)。

## 角色装扮

打开「角色资料 → 胡桃 → 立绘」。默认装扮下方显示「折梅留芳」和说明。选「宿雪桃红」后，名称和说明一起切换。换成英文时应保留当前装扮，显示 Cherries Snow-Laden。选回默认款再横滑到其他角色，核对新角色的默认装扮。只有一套的角色也显示资料，缺少皮肤图时显示「暂无立绘」并保留文字。

[角色资料页](../entry/src/main/ets/pages/WikiAvatarPage.ets) 的 `splashCard` 在立绘下读取当前装扮。切换语言按装扮 ID 恢复选择。名称和说明沿用随包或已验证快照的本地化数据，读取文字无需下载立绘。交互回归见[图鉴选择与切换](../tests/wiki-route-ownership.cjs)。

## 武器精炼和怪物引文

- 「武器资料 → 护摩之杖」精炼 1 的 20%、0.8%、1% 应突出显示。切到精炼 5 时应变为 40%、1.6%、1.8%。生命值低于 50% 的条件保持普通字重。
- 「怪物资料 → 深罪浸礼者」的笔记引文使用斜体，首段和末尾出处保持正体。切换简中、英文和深浅主题，核对换行、英文单词间空格和数字可读性。

[WikiMetaService](../entry/src/main/ets/service/WikiMetaService.ets) 保留原有纯文本供其他功能使用。仅在展示当前说明时解析游戏数据中的 `<color=#99FFFFFF>` 和 `<i>`，片段拼接结果必须与清洗后的全文一致。未知、残缺、嵌套或过长的标记回退到纯文本。[WikiDetailText](../entry/src/main/ets/components/WikiDetailText.ets) 使用主题资源色和原生文字片段。随包中英文样例和异常输入见[图鉴数据回归](../tests/wiki-monster-drops.cjs)。

两个详情页使用同一个按引用传参的 ArkUI `@Builder`，切换精炼时成对更新原文和带标记的说明。皮肤图直接绑定当前装扮字段，缺失时保持占位。材质、可选文字和说明所在表面由 [UI 回归](../tests/ui-material.cjs)核对。
