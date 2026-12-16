# 维护者交接

当前发布版本为 **2.0.1.0**，对应 Windows 的 `2.0.1` 标签。`AppScope/app.json5` 中的 `versionName` 决定用户看到的版本，`versionCode` 是用于系统升级的递增整数，当前为 `2000201`。早期对照快照为 `3b7475e`。当前功能核对使用 [Remastered ae39e13](PORT_PARITY.md) 和 Snap.Metadata 7.2 固定导出。更新参考仓时保留已确认的发布版本，发版时同步校验 HAP 清单与 Release 标签。

最低和目标系统均为 HarmonyOS API 26，设备类型为 phone、tablet、2in1。模块与持久化入口见[工程地图](ARCHITECTURE.md)和[数据与互通](DATA_AND_INTERCHANGE.md)。

## 日常开发

- 用 `git status -sb` 确认原有修改。日常工作在 `dev`，已有开发副本在没有本地冲突时用 `git switch dev`、`git pull --ff-only` 同步。首次检出见 [README](../README.md#从源码开始)。
- 从[当前待办](PORT_TODO.md#当前待办与设备复测)选一个能独立验证的改动。写同模块的回归和文档，明确影响的操作、例外与复测步骤。沿用现有短提交标题即可。
- 用 `git add -- <具体文件>` 选择改动。提交前看 `git diff --cached`，执行 `git diff --cached --check` 与 `bash ci/check-privacy.sh`。保留用户的未提交文件，真实设备资料留在忽略目录。
- 直接推送 `dev` 即可。需要协作时可以用短期分支和 PR，避免长期并行维护多个版本。没有额外审批步骤。

## CI 与交付

回归、原生检查和打包只在 [GitHub CI](https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/actions/workflows/ci.yml) 执行。推送 `main`、`dev` 或提交 PR 会触发工作流。需要重跑时在 Actions 选择目标分支，按[测试说明](TESTING.md)核对 SHA、四个任务和构建证明。

开发环境可用带 API 26 SDK 的 DevEco Studio 查看项目。新环境需要配置时只在根目录缺少 `build-profile.json5` 的情况下复制 [CI 工程模板](../ci/build-profile.ci.json5)。开发者自己的签名配置与 `local.properties` 不入库。

## 同步稳定版

维护者选定一个通过 CI 的 `dev` 提交后，再从干净工作区同步。用明确的提交号，避免把此后推送的新功能带入稳定版。

```sh
git fetch origin
git switch main
git merge --ff-only origin/main
git merge --ff-only <选定的已验证提交号>
git push origin main
git switch dev
```

若无法快进，先检查分歧，保留两侧提交。同步分支不改发布版本、不自动打标签。需要发布时从确认过的运行取出未签名 HAP 和报告，核对包名、API、版本、提交与摘要。设备验证先确认授权和签名，再覆盖安装，保留原数据。设备不在线时标注待复测。最近的真机证据见 [12 月 16 日平板调试](DEVICE_VALIDATION_2026-12-16.md)。

## 更新游戏数据

以下是对已准备在本地的来源做离线检查；`--source` 分别要求 Genshin 根目录或 CHS 目录，不能混用：

```bash
python3 scripts/update-compact-metadata.py --source '<Snap.Metadata 导出>/Genshin' --revision '<40位提交号>' --include-challenges --check
python3 scripts/generate-game-locales.py --source '<Snap.Metadata 导出>/Genshin' --windows-strings '<Windows源码>/Resource/Localization' --upstream-revision '<40位提交号>' --check
```

`--check` 返回差异时先审查来源、ID/曲线/材料引用及缺项。确认后，compact 脚本用 `--apply` 写回；语言脚本去掉 `--check` 生成。导出来源需要包含所有脚本要求的语言表、`ProfilePicture.json` 与 `Chapter.json`。完整规则见 [15 语言元数据说明](LOCALIZED_GAME_DATA_2026-11-11.md)。

通用素材/热更发布由独立的 [snap-hutao-data 数据仓](https://github.com/aichi-chishan/snap-hutao-data)维护：先对固定来源增量生成，再检查清单版本、大小与哈希，经审查后发布；不要在客户端占位页补胡桃云功能。仓内 [fetch-metadata-icons.py](../scripts/fetch-metadata-icons.py) 是针对固定角色/武器集合的补图工具，`--source` 要传 `Genshin/CHS`，不是任意新版本的全量同步器；它会联网，不属于离线回归。新增版本要先审查其固定 ID 和采集范围，不能裸跑默认的 ignored 路径。

语言/显示投影只改显示文本，不改业务 ID、原名、数值、归档或文件互通字段。保留未知条目和可解释占位，不能因上游缺翻译或缺图删用户记录。成就/祈愿数量是版本数据，不把旧测试清单中的固定数量当永久断言。

## 已验证与后续复测

- [当前设备复测](PORT_TODO.md#当前待办与设备复测)覆盖本轮 `dev` 改动。同步稳定版之前，应核对要发布的提交号和实际复测范围。
- 离线角色、养成、祈愿和存储的[回归与设备复测清单](TESTING.md#2026-12-16-离线移植验证)区分主机行为数据和设备上的实际体验。

- 发布时的主机测试、原生构建和 Linux CodeLinter 已知问题记录在[11 月历史验证记录](TESTING.md#2026-11-16-验证记录)。

- 实用便笺和四款装饰卡的 [Form 验收](DESKTOP_WIDGETS.md)、[祈愿拉取与恢复](WISH_REFRESH.md)和[应用动效](MOTION.md)分别记录使用步骤与合成场景。复测当前 `dev` 时要重新核对构建提交号，下面的设备数据属于此前版本。
- 在 MatePad Pro API 26 上复验了国服祈愿增量刷新、导出保存及重新读取。测试档案由 2,559 行归并为 1,616 条逻辑记录，其中常规祈愿 1,601 条、颂愿 15 条。读取视图保留了存档里的原始行。
- 性能对照各采集 10 次冷启动和 10 次预热后的祈愿页切换。系统冷启首帧中位数由 274 ms 变为 267.5 ms，祈愿卡数据发布中位数由 637.899 ms 变为 495.707 ms。测量所用包与原始口径见[性能复测记录](PERFORMANCE_RETEST.md)。
- 首次进入祈愿、角色和设置的懒加载，以及最近调整的图鉴、账号弹层、周期统计和小窗布局，是下一轮交互复测的重点。[测试说明](TESTING.md) 有对应步骤。
- 当前怪物图标回退涉及 `UI_ActivityIcon_GamblingChess_Hachi`、`UI_MonsterIcon_LavaTitan_01`、`UI_MonsterIcon_Samurai_Kairagi_05`。更新素材时随上游检查这些文件。武器背景和怪物掉落的 DisplayItem 映射已在仓内。
- [Linux 构建记录](BUILD_ENVIRONMENT.md) 保存 API 24 时期的环境；现行兼容版本以 [CI 工程模板](../ci/build-profile.ci.json5) 和打包清单为准。
