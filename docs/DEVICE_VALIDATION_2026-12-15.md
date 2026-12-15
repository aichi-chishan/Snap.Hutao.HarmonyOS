# 鸿蒙移植与平板验收 · 2026-12-15

应用版本保持 2.0.1.0，最低和目标系统均为 HarmonyOS API 26。本轮对照 [Windows Remastered ae39e13](https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/tree/ae39e13cfd48fecf7adb5d5d5e45066cce9db5bb) 与 [Snap.Metadata 7.2](https://github.com/SnapHutaoRemasteringProject/Snap.Metadata/tree/fb3e2692579495c6b181403da01fde1e5b8f9193) 的公开源码。测试设备为横屏 MatePad Pro，分辨率 2560 × 1600。使用已有安装覆盖升级，未卸载、重置、切换账号或操作 Windows 版用户数据库。

## 验收边界

- [点击修复版 970544c](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49460905606) 通过全部四个任务。在本机核对 GitHub 构建证明、离线签名和验签，确认签名前后入口字节码一致、签名与设备已装应用相符。已在这台设备覆盖安装并复验点击和存储设置。
- [图鉴文字和突破按钮调整 0e1e80e](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49462332996) 通过 102 套主机回归、仓库检查、原生 Lint 和构建。CodeLinter 扫描 401 份文件，0 错误、20 警告。未签名 HAP 为 98,612,356 字节，SHA-256 为 `d3a501b8960456ae548447668483765e3f658f3f88414bea88035fe100b0eac6`。设备断开前没有取得该版安装完成的回执，以下实测不包含该版的图鉴改动。
- [构建验证](TESTING.md)包含 45 份压缩文本、2,290 张预览、118 张仅按需取得的角色立绘与 9,822 字节的祈愿星级索引。随包星级只用于统计和显示。用合成档案核对展示、数据库原值以及导出值，未改动真机档案。

## 设备交互

| 路径 | 现象和复验结果 |
| --- | --- |
| 深境螺旋 | 中间版本点击敌人图标中心无响应，点边缘可打开。修复后中心可打开含 Lv.94 和数量的敌人详情 |
| 武器资料 | 直接点击图标从若水切到猎人之径。切换列表、网格后仍定位到所选武器 |
| 角色资料和我的角色 | 温迪命座从第一项切到第六项再返回。名称、说明和特殊效果随选中项更新。名片中的命座图标可打开对应详情并返回 |
| 其他图鉴与成就 | 核对无相之雷同名掉落的不同品质，包括角斗士的终幕礼的五星、四星和教官的四星、三星。成就网格进入挑战者第二辑，侧栏和返回网格均定位到当前分类 |
| 周期与祈愿 | 切换剧诗第 31、30、31 期，检查汇总和星章随期次变化。查看已存深渊及幽境战绩、祈愿总览和历史。未发起账号刷新 |

点击问题出现在带长按复制的嵌套图片上。[MetaIcon](../entry/src/main/ets/components/MetaIcon.ets) 对有外层操作的图片使用被动命中，独立图片仍可复制。回归见[图标点击](../tests/meta-icon-lifecycle.cjs)、[图鉴命座](../tests/wiki-avatar-constellations.cjs)及[周期详情](../tests/challenge-period-display.cjs)。

## 存储空间

通过系统专属下载目录检查「数据」「缓存」和「导出」。全部 2,408 张中已有 87 张离线原图，约 3.9 MiB。另有 75 张按需缓存，约 7.3 MiB。按当时状态预估全部还需下载 209.3 MiB，图标 109.2 MiB，立绘与名片 100.1 MiB。文件状态或下载来源改变时估算会变化。

验证按需开关在升级后保留，测试后恢复开启。范围恢复为全部，导出到专属位置仍关闭。只读校验完成 87 张，按组移除前显示 87 张和约 3.9 MiB，选择取消。复核时原有 87 张原图和 75 张缓存的摘要未变。未在真机确认移除或清空缓存，实际移除、文件替换、暂停与并发行为由 [CI 临时目录回归](../tests/download-library.cjs)覆盖。

## 深浅色适配

- **适配结论**　深色跟随系统、高级材质高档时，在图鉴观察到部分说明文字与壁纸叠加。图鉴文字调整仍需在两种主题下复测。
- **工程改动**　图鉴说明与突破操作沿用 [UiSurface](../entry/src/main/ets/common/UiSurface.ets) 和双主题资源。选择态增加轮廓，内层滚动沿用原生渐隐。避免在渐隐上重复叠加前景模糊，参见[前一天的对照](DEVICE_VALIDATION_2026-12-14.md)。
- **切换与验证**　保留系统换色优化和材质降级逻辑。[材质测试](../tests/ui-material.cjs)检查样式及资源，未实测帧时间或主题切换耗时。

## 断开设备以后的 GitHub CI

以下改动只经过 GitHub Actions 验证。未使用设备上的账号、文件或实时接口。发布版本和目标设备类型不变。

| 路径 | 验证范围 |
| --- | --- |
| [角色、养成和活动](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49464596923) | 角色面板与单人、批量文本导出区分基础值和加成。角色圣遗物词条计入初始一次。养成目标按 A/E/Q 和突破展示，按项目时区换日。活动奖励与日历跳转分开 |
| [离线战绩、存储和导入](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49468757566) | 合成 Windows 库覆盖历史查询池号 0 和跨 UID 的 64 位记录，确认导入后回读 UIGF 4.2。三个周期页面在无账号时只读导入记录。验证暂停、同名冲突和断点继续 |
| [界面材质](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49469284161) | 85 个纵向滚动位置显式依赖材质模式与档位。账号页和签到页留出标题栏空间。该数字来自源码检查 |
| [档案和资源更新](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49471420791) | 祈愿归档编号重排后保留 UID。切入颂愿后直接展示总览。成就用状态判断完成，展示明确的累计进度。游戏数据更新在新快照中复用同源且摘要一致的文件 |
| [图鉴按需读取](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49472009475) | 进入角色图鉴不会加载语音和故事文件。展开时共享请求，切角色、语言或离开页面后拒绝旧结果。长文读取失败时保留基本资料并提供重试 |
| [恢复下载目录](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49472801780) | 临时文件系统覆盖应用内图片的只读浏览、按组迁移、取消、同名文件、短写和变更。未签名包为 95,805,165 字节，校验 46 份文本源、270 张分表以及全部图片清单 |
| [更新确认](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49473576860) | 旧确认不能覆盖其他进程刚选定的快照。切源、离开设置或其他更新结束后需要重新确认。模拟关闭写入句柄时报告错误，复验后续操作仍可执行 |
| [图片可见性](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49474428966) | 名片和立绘等待前台可见后再读取原图，离开页面时停止没有其他使用者的请求 |
| [养成候选](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49476054064) | 校验 122 人合成离线候选、筛选后仍保留勾选、刷新重排和装备更换。未提供命座数时保留未知 |
| [养成批量编辑](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49478132709) | 按角色和武器分组，覆盖前核对同编号旧目标。SQLite 测试用 501 个目标跨批次核对，确认前 4 次读取，写入事务中再读 5 次 |
| [角色与祈愿](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49479046864) | 角色列表与网格改为按需渲染，切换布局后定位选中角色。颂愿按实际星级显示进度，历史在重叠卡池中取最晚实际结束时间 |
| [空间预检与断网](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49479975095) | 更新前后台扫描、取消和超时、断网时复用缓存、暂停后的文件计数。API 26 未签名 HAP 为 95,981,179 字节 |

### 性能口径

- [分表读取](../tests/game-metadata-localization.cjs)统计 zlib 替身收到的解压输出长度。在[目录恢复版的检查](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/runs/49472801780)中，英文整份语言包为 7,703,102 字节，章节表为 4,556 字节，成就与分类表合计 245,023 字节。角色资料的轻量读取为 1,521,050 字节，随后按需恢复完整表的读取为 8,408,203 字节。两次读取分别计数，展开长文时仍需处理完整表。9,796 条语音和故事的富文本延迟到按行显示时清洗。
- [增量更新](../tests/game-data-cohort.cjs)用 85 项的合成清单，保留 83 项，改变一份同长度语言数据并新增一张与既有图片字节相同、路径不同的图标。文件正文只请求两次，共 47,322 字节。复用 10,195,384 字节，校验总量 10,242,706 字节。旧快照仍可回滚。没有发布方摘要的真实旧数据源不能获得相同收益。
- [养成同步](../tests/cultivation-planning.cjs)的合成样本包含 21 名角色、22 份草稿，触发 1 次角色列表请求、2 页突破数据和 21 份天赋详情。相同角色的独立目标分别保留。
- 上述计数均取自 CI。网络协议开销、设备内存峰值、首帧和滚动帧率需独立采集。

## 后续真机复测

先检查已装提交。复测高对比壁纸上的图鉴正文、武器突破开关以及手机单栏和二合一键鼠交互。首次引导的全新安装流程使用独立测试环境，避免清除现有设备的数据。

在独立测试档案中依次验证离线战绩切换、手机活动奖励半窗、养成库存跨日、背包对比与图鉴展开。用可舍弃的原图样本复测系统下载目录失效、恢复、迁移和暂停。保留真实用户的原图、登录状态与全部业务档案。
