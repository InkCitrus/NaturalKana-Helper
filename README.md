# NaturalKana Helper

[English](README.en.md) · [构建与使用](docs/STANDALONE_HELPER.md) · [维护方式](docs/MAINTENANCE.md) · [版本记录](CHANGELOG.md)

独立维护的 macOS AI 润色小助手，基于 [NaturalKana](https://github.com/cyber917/NaturalKana) 的菜单栏小助手衍生。配合现有输入法使用：写完一句话，按快捷键查看建议，点击采用。

当前版本：**1.9（构建 20）**，已验证 Apple Silicon Mac。在私有仓库 [InkCitrus/NaturalKana-Helper](https://github.com/InkCitrus/NaturalKana-Helper) 中独立维护。

## 功能

- **按句润色**：没有选中文字时检查光标所在句；光标在末尾时检查最后一句。有选区时检查选区。
- **精确替换**：采用建议前核对原文，只替换检查时记录的范围。
- **六种语言**：日语、英语、中文、韩语、法语和俄语，可按语言开启联网建议。
- **对方常见理解与补充原意**：每次润色同请求返回一句「对方通常会怎么理解原句」的释义（使用「AI 解释语言」），即使没有改写候选也会显示；卡片提供可选的「我想表达…」入口，用中文等熟悉语言补充原意后核对具体差别并给出原文语言改写，采用时沿用现有原文核对与替换流程。
- **正确也给参考**：原句没有语法问题时，标注「原句语法通顺」，并给出更礼貌或更正式的说法，例如日语丁寧語、英语书面体。礼貌原句的口语版默认不生成，可在设置里打开「原句正确时也给口语说法」。
- **按需解释**：对某条建议有疑问时，点它旁边的「?」或按 ⌥+数字，AI 用单独设置的解释语言简短说明为什么这样改。不点就不请求，普通检查不额外消耗 token。
- **不管标点**：不检查标点，不替原句补句号或问号，标点的增删也不标出。
- **AI 标记改动**：润色时同时返回完整修改词语／片段，避免日语词尾单独变蓝；标注缺失或无效时显示原色，不额外请求。
- **独立设置窗口**：菜单栏打开设置、配置模型服务、修改快捷键，无需运行上游输入法。密钥保存在 macOS 钥匙串。

已验证 DeepSeek 的六语内置例句，其他服务接口保留自上游；当前维护重点是独立 macOS 小助手。仓库中的上游移动键盘、输入法、Windows 实现与历史说明保留供参考。

## 构建与启动

本机验证环境为 Command Line Tools 的 **Swift 6.4、macOS 26.5 SDK、arm64**。首次构建先按[固定本地签名](docs/STANDALONE_HELPER.md#fixed-local-signing)创建代码签名证书，并绑定它的 SHA-1 指纹：

```sh
python3 tools/standalone_signing.py --configure <证书的40位SHA1指纹>
```

之后在仓库根目录运行：

```sh
bash tools/build_standalone_helper.sh
```

产物位于 `.build-local/standalone/NaturalKana Helper.app`。将其安装到固定的 Applications 目录，安装后移除暂存副本。详细构建参数、系统权限和测试命令见[独立小助手说明](docs/STANDALONE_HELPER.md)。

签名配置保存在 Git 忽略的 `Config/LocalSigning.json`，仅记录证书指纹；私钥留在钥匙串。后续构建复用同一身份，证书不可用时停止，不会自动退回临时签名。首次使用时，可核对请求方为 `codesign`、密钥为自己的签名证书，再选择「始终允许」，减少同一密钥的重复确认。

首次切换签名后，小助手读取已保存的 API 密钥也可能单独弹出钥匙串密码提示。若请求方为 **NaturalKana Helper**、项目为 **NaturalKana.provider**，这是本应用保存的服务商密钥；在 Mac 上自行输入钥匙串密码并选择 **Always Allow／始终允许**。只选「允许」仅对本次生效。这与 `codesign` 的签名密钥许可、系统控制权限分别管理，密码弹窗不一定提供 Touch ID。[Apple 钥匙串许可说明](https://support.apple.com/guide/keychain-access/kyca1243/mac)

应用运行在菜单栏，默认不显示在 Dock。打开菜单栏气泡 → 设置，填写自己的模型接口和 API 密钥，并开启表达建议。macOS 需要允许应用控制文本输入框；本机 macOS 27 英文界面的入口是 **System Settings → Privacy & Security → Device Control and Data Access**。

## 升级后仍提示权限不足

即使开关显示开启，旧记录也可能不再匹配新版。早期构建使用 ad hoc 临时签名，升级后代码身份会变化；macOS 会同时校验签名身份，而不只看应用名和路径。现在默认使用固定本地证书，以保持更新前后的身份。从旧临时签名切换到固定证书时仍需重新授权一次；更换证书、安装位置或系统策略变化也可能要求确认。

1. 退出小助手，进入上面的 **Device Control and Data Access**；旧版 macOS 中该项可能叫 **Accessibility／辅助功能**。
2. 仅移除旧的 **NaturalKana Helper.app** 记录。
3. 点击 `+`，重新添加实际安装位置的应用（通常是 `~/Applications/NaturalKana Helper.app`），开启开关。Touch ID／密码验证由你自行完成。
4. 重新打开小助手，按 **Control + Option + J** 测试。

可双击 [权限修复指引](tools/open_standalone_permissions.command)，或在仓库根目录运行：

```sh
zsh tools/open_standalone_permissions.command
```

脚本会定位当前安装版、在 Finder 中显示应用，并尝试打开对应的权限页面；具体授权仍由你在系统设置中确认。它不会清空权限数据库、重签或启动应用。详细原因、指定路径和自动化边界见[升级后的权限](docs/STANDALONE_HELPER.md#permissions-after-updates)。

## 快捷键

| 操作 | 默认快捷键 |
| --- | --- |
| 检查选区或光标所在句 | Control + Option + J |
| 全选输入框并检查 | Control + Option + Shift + J |
| 采用建议 | 点击候选或按对应数字 |
| 查看修改原因 | 点击候选旁的 ? 或按 Option + 对应数字 |
| 关闭建议 | Esc |

Typora 使用原生选区取句，替换前再次核对原文；公式或表格内无法可靠取句时，请手动选中要润色的文字。CotEditor 使用普通文本编辑路径。每次检查限一行、最多 200 字。部分应用需要先手动选句。系统分句器对俄语 `г.` 等歧义缩写可能拆句；法语的保守语言门控可能过滤部分短句，详见[已知边界](docs/STANDALONE_HELPER.md#behavior)。

## 维护与验证

`main` 是本衍生项目唯一的维护分支，完整历史都在其中；`origin` 指向自己的私有仓库，`upstream` 跟踪原项目。通用修复和独立产品适配分别提交。详见[维护方式](docs/MAINTENANCE.md)。

1.9 已通过 **273 项测试、56 个测试组**；1.4 的本地独立属性测试覆盖 **29,216 个案例**。测试接口和语言门控的样本通过，不代表任意文本都能正确改写。

## 来源与隐私

衍生基准为 NaturalKana 提交 `9edd364d502d8344d581d7602efc8ec98a199491`，保留原 Git 历史。此项目独立维护，来源关系和上游文档见[上游来源](docs/UPSTREAM.md)。

联网检查会将当前句子、表达偏好和命中的词库内容直接发送给配置的模型服务商。API 密钥保存在 macOS 钥匙串，源码和测试中不包含用户密钥。

保留 [LICENSE](LICENSE)、[第三方来源与说明](THIRD_PARTY_NOTICES.md) 和 [licenses/](licenses/)。上游 NaturalKana 基于 azooKey 与 azooKey-Desktop；相关代码、字典、模型及数据保留各自许可。

设置 → 通用中可分别选择「界面语言」与「AI解释语言」。解释语言控制原句释义、原意核对与修改原因，润色句子保持原文语言。建议卡片会按屏幕可用空间滚动，保留原句可见。
