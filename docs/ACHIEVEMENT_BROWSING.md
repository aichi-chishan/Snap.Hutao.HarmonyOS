# 成就档案与宫格搜索

在成就管理页切换到宫格，输入成就编号、版本号、标题或描述。点开一个匹配分类，列表会保留搜索词、完成状态与每日委托筛选，只显示该分类里的匹配项。返回宫格后可继续查看其他匹配分类。列表中手动选择分类会清空搜索词。

- 页内返回、Esc 和独立窗口系统返回每次只处理一层。先收起粘贴入口或新建档案输入框，再从分类详情回到宫格，之后清空搜索词。窄窗口内嵌页沿用同一返回顺序。
- 「清除筛选」同时清空关键词、分类、完成状态和每日委托条件。排序和列表、宫格偏好保持不变。打开分类和返回都不会改写视图偏好。
- 切换档案、重载档案列表或完成备份还原后，先前打开的档案选项及导入、导出和删除菜单失效。等列表更新后重新打开菜单即可操作当前档案。展开粘贴入口仍须点击系统粘贴按钮才会读剪贴板。

## 复测

1. 选择一个包含多个成就的分类，按其中一个成就的编号搜索。从宫格打开后应只有这一条。再用能匹配多个分类的描述词搜索，切换宽窄窗口、返回宫格，核对结果总数和原分类的位置。
2. 组合「未完成」与每日委托，进入分类，勾选最后一个结果。确认可返回匹配宫格或清除筛选。使用输入法时检查预编辑文字不会触发跳转。
3. 用专用测试档案在另一窗口切档或还原同编号档案。旧菜单与选项应失效，不应弹出删除确认、文件选择或启动保存。重新打开后再检查正常切换。

[成就页回归](../tests/achievement-page.cjs)覆盖数据和回调，[桌面导航](../tests/desktop-navigation.cjs)与[独立页面入口](../tests/page-entries.cjs)覆盖返回接线。原生菜单关闭时机、输入法与滚动位置需在 API 26 设备复测。

## 从外部打开 UIAF 粘贴入口

Windows 的 [AppActivation](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb/src/Snap.Hutao.Remastered/Snap.Hutao.Remastered/Core/LifeCycle/AppActivation.cs#L330-L359) 处理成就导入协议。鸿蒙版在现有入口 Ability 中为 `hutao://achievement/import` 单独声明浏览动作。URI 匹配字段见 [OpenHarmony 的模块配置](https://github.com/openharmony/docs/blob/master/zh-cn/application-dev/quick-start/module-configuration-file.md#skills标签)，网页唤起方式参见[鸿蒙开发指南](https://developer.huawei.com/consumer/en/doc/HarmonyOS-Guides/navigating-between-web-and-apps/)。

1. 发起方以查看数据动作打开上述固定链接。地址中不用携带档案编号或导入内容。应用只响应完全匹配的地址，忽略附带查询参数、片段、端口或其他路径的请求。
2. 等待当前窗口和档案就绪。未建档时先按页面提示创建档案，然后手动展开导入菜单。已有档案时可直接看到系统粘贴按钮。在同一个独立成就页再次唤起时复用此页。
3. 核对目标档案，主动点击系统粘贴按钮。只有粘贴授权成功才读取剪贴板。仍需核对 UIAF 预览和策略后确认写入。关闭粘贴入口或切换档案会使旧按钮失效。

[启动回归](../tests/entry-window-lifecycle.cjs)覆盖先显示窗口与先进入前台两种顺序、重复唤起和不支持的地址。[页面入口](../tests/page-entries.cjs)检查窗口间事件隔离及离开后的监听清理。设备复测时，从外部应用分别冷启动、热启动，检查不同系统的链接分发与粘贴授权弹窗。只用专门的空档案和合成 UIAF。
