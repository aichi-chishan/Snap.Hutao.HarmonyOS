# 技术文档

日常开发在 `dev`，稳定版本在 `main`。先看[项目约定](../AGENTS.md)和[路线图](../ROADMAP.md)。功能说明随代码维护，带日期的文档保留当时的验证条件。

| 维护任务 | 从这里开始 |
| --- | --- |
| 查看近期开发进度、下一轮任务和设备复测 | [验收记录](TESTING.md#档案恢复与离线体验) · [移植清单](PORT_TODO.md#当前待办与设备复测) |
| 对照 Windows 命令、查看已接通入口与待补功能 | [移植核对表](PORT_PARITY.md) |
| 找到某项功能的页面、状态、服务和持久化实现 | [工程架构与模块地图](ARCHITECTURE.md) |
| 接手项目、配置环境、复测性能 | [维护者交接](HANDOFF.md) |
| 选择便笺内容、名片背景、时钟和生日倒计时 | [桌面卡片](DESKTOP_WIDGETS.md) |
| 管理下载目录、离线原图和构建体积 | [下载目录与资源验证](DOWNLOAD_LIBRARY.md) |
| 理解本地档案、导入导出与资源更新 | [数据与文件交换](DATA_AND_INTERCHANGE.md)、[业务备份](BACKUP_FORMAT.md) |
| 执行离线测试与构建 | [测试与验收](TESTING.md)、[CI 配置](../.github/workflows/ci.yml) |
| 核对窄屏、跨窗口与首次导入 | [设备复测](PORT_TODO.md#当前待办与设备复测)、[窗口切换与数据迁移](DATA_AND_INTERCHANGE.md#从-windows-迁移) |
| 核对成就筛选、读取失败恢复和 UIAF 回滚 | [成就浏览](ACHIEVEMENT_BROWSING.md) |
| 查看祈愿拉取窗口、分页、取消和断网重试 | [祈愿刷新](WISH_REFRESH.md) |
| 调整切页、按钮回弹和减少动态效果 | [应用动效](MOTION.md) |
| 查询 UP 历史、倒计时、详情返回和双池口径 | [祈愿历史](WISH_HISTORY_OFFLINE_2026-10-05.md) |
| 核对挑战日程、命座与大档案读取 | [周期战绩](CHALLENGE_PERIODS.md) |
| 理解趋势、分池及最近有效期次 | [账号洞察图表](INSIGHTS_CHARTS.md) |
| 检查图鉴按需加载、术语、元素色与武器精炼 | [图鉴详情](WIKI_DETAILS.md) |
| 核对角色导出、离线养成、库存与经验折抵 | [角色导出与养成库存](CHARACTER_AND_INVENTORY.md) |
| 手动录入武器和检查跨档草稿 | [武器精炼和 UIIF](DATA_AND_INTERCHANGE.md#手动录入武器精炼) |
| 更新游戏元数据、语言文本和图标 | [本地化游戏数据](LOCALIZED_GAME_DATA_2026-11-11.md)、[界面语言资源](UI_LOCALE_COVERAGE_2026-11-11.md) |
| 复核离线角色、养成补算、档案搜索和导出位置 | [12 月 16 日离线回归和设备清单](TESTING.md#2026-12-16-离线移植验证) |
| 核对平板词条、立绘、圣遗物、强敌头像及整张武器列表 | [12 月 16 日 MatePad Pro 实测](DEVICE_VALIDATION_2026-12-16.md) |
| 复核近期移植、图标点击与下载分组 | [12 月 15 日平板与 CI 验收](DEVICE_VALIDATION_2026-12-15.md) |
| 复核控件材质、平板交互与应用体积 | [深浅色与材质](THEME_2026-12-14.md)、[API 26 平板记录](DEVICE_VALIDATION_2026-12-14.md) |
| 修改账号和后台刷新 | [账号状态归属](ACCOUNT_SESSION_OWNERSHIP_2026-10-05.md)、[后台与窗口修复](BACKGROUND_WINDOW_FIXES_2026-11-11.md) |
| 检查某一具体版本的互通规则 | [文件互通核对](FILE_INTEROP_2026-11-11.md)、[背包与库存档案](BACKPACK_OFFLINE_ARCHIVES_2026-10-05.md) |

## 历史参考

仓库保留了按日期命名的功能审计、性能和构建记录，方便追溯某一改动的依据。Windows 对照见 [11 月 11 日功能审计](UPSTREAM_FEATURE_AUDIT_2026-11-11.md) 和 [10 月移植计划](PORT_ROADMAP_2026-10-25.md)。[Linux 工具链记录](BUILD_ENVIRONMENT.md) 保留了早期 API 24 兼容阶段的环境。当前工程最低及目标版本均为 API 26，以工程模板、实际打包清单和本次回归为准。
