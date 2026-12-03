# 独立衍生项目维护

[首页](../README.md) · [构建和测试](STANDALONE_HELPER.md) · [版本记录](../CHANGELOG.md) · [来源](UPSTREAM.md)

## 定位

NaturalKana Helper 独立维护 macOS 菜单栏润色小助手，配合用户已有的输入法使用。当前应用名称和 Bundle ID 保持稳定，已安装的设置、密钥和系统授权继续沿用。

上游多平台源码继续保留，便于追踪来源、比较变化与选择性合入修复。当前发行和维护入口以独立小助手为主，原多平台开发说明仅供参考。

## Git 结构

- `main`：本衍生项目唯一的维护分支，早期独立适配的提交也都在其中。原 `standalone-helper` 分支已于 2026-10-27 合入 `main` 后删除。
- `upstream`：原 NaturalKana 仓库，用于获取原项目的变化。
- `origin`：自己的私有仓库 [InkCitrus/NaturalKana-Helper](https://github.com/InkCitrus/NaturalKana-Helper)。
- 完整上游历史和 `upstream/main` 保留，适配基准为 `9edd364d502d8344d581d7602efc8ec98a199491`。

私有远端仓库沿用完整历史，默认维护分支为 `main`。日常修改从 `main` 建分支，验证后合入并向 `origin` 推送；`upstream` 保留为原项目的获取来源。

## 提交与上游更新

将通用问题修复、独立应用适配、维护文档分别提交。已整理的三个起始提交为：

| 提交 | 内容 |
| --- | --- |
| `682cb34` | DeepSeek 非思考模式参数与兼容测试 |
| `c93e100` | 当前句选取、多语高亮、引号边界与回归测试 |
| `340c1c6` | 独立设置、构建脚本、图标与说明 |

更新上游时，先 `git fetch upstream` 并审阅差异，再按本项目需求合入具体修复。产品适配继续在本项目维护。需要回馈上游时，另建针对上游基线的分支，只选取相关通用修复、整理描述并运行测试；PR 单独决定。

## 版本与发行

当前应用版本为 1.9.1（构建 21）。运行代码修改后，在构建脚本中更新版本和构建号，并在 CHANGELOG 记录用户可见变化。只有文档或仓库维护变化时保持应用版本。

发行使用 `tools/build_standalone_helper.sh`，携带原 LICENSE、THIRD_PARTY_NOTICES 与 licenses 目录。产物先放在暂存目录，校验通过后更新固定安装位置，再移除暂存副本。

默认使用[固定本地代码签名](STANDALONE_HELPER.md#fixed-local-signing)。首次创建并信任代码签名证书后，通过 `tools/standalone_signing.py --configure <SHA1>` 绑定；`Config/LocalSigning.json` 被 Git 忽略，私钥保留在钥匙串中。后续更新源码时保留这份配置及同一证书／私钥。证书缺失、无效或配置错误时构建停止，不会自动切回临时签名或换用其他证书。

从旧 ad hoc 签名首次切换到固定证书时，需要重新关联 Device Control and Data Access 中的这一条授权。两个不同代码构建和完整小助手已通过相同证书要求的验证；实际系统授权仍需在安装后检查。首次签名可核对 `codesign` 对这一把密钥的请求并选择「始终允许」，不在脚本中保存密码或放宽其他密钥的访问。

升级后开关已开启但仍报无权限时，按[权限修复指引](STANDALONE_HELPER.md#permissions-after-updates)重新添加同一安装位置的当前版本。仓库提供 `tools/open_standalone_permissions.command` 来定位应用并打开设置；它不修改授权记录。仅更新这些文档或引导脚本，无需重建应用。

## 验证

- 共享核心由 `.github/workflows/core.yml` 执行测试、公开源码检查、保留资源的词典复现和 Shell 语法检查。
- CI 使用测试替身，无需用户 API 密钥，也不需要操作本机辅助访问权限。
- 运行代码修改后执行相关回归；分句和高亮变化应覆盖六语、Unicode 和精确替换范围。
- 真实模型测试使用明确的测试例句，记录服务商、结果和耗时，完成后恢复原偏好。
- 用户密钥、本机配置、编译缓存和签名产物留在 Git 版本控制之外。

本地 1.9.1 已通过 274 项完整测试；1.4 的独立属性测试覆盖 29,216 个案例。未来远端 CI 的实际状态以运行结果为准。

继承的 Windows 发布流程位于 `upstream-workflows/release-windows.yml.example`，作为来源参考保存，不属于当前 Actions 发布入口。
