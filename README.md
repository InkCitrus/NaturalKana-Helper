# NaturalKana Helper

[English](README.en.md) · [详细说明](docs/STANDALONE_HELPER.md) · [更新记录](CHANGELOG.md) · [参与贡献](CONTRIBUTING.md) · [安全说明](SECURITY.md) · [维护方式](docs/MAINTENANCE.md)

一个轻量的 macOS 菜单栏 AI 润色小助手，配合你平时用的任何输入法工作。写完一句话按快捷键，就能看到母语者会怎么理解这句话、怎么说更自然，点一下或按数字键即可原位替换。

当前版本：**2.0.1**（Apple Silicon Mac，零第三方运行时依赖）。基于 [NaturalKana](https://github.com/cyber917/NaturalKana) 的菜单栏小助手独立维护。

<p align="center">
  <img src="docs/images/suggestion-intent-card.png" alt="NaturalKana Helper 原意核对与润色浮窗" width="560">
</p>

<p align="center">
  <img src="docs/images/history-browser-sync.png" alt="桌面端历史窗口与浏览器实时双向同步视图" width="820">
</p>

## 主要功能

- **随写随查，精确替换**：不选中文字时自动检查光标所在句（光标在末尾时检查最后一句），有选区时检查选区；采用前会再次核对原文，只替换对应范围，支持 Typora 与常见编辑器。
- **先看「对方会怎么理解」**：每次润色同时用一句简短的话说明原句按字面通常会被怎么理解。就算语法完全通顺、没有改写候选，也会显示这条释义，避免把「没语法错误」误当成「意思表达对了」。
- **「我想表达…」原意核对**：发现对方理解的和你想说的有偏差时，可以直接在卡片里用中文等熟悉的语言补充原意。助手会指出具体差别，并给出原文语言的改写，点击即可沿用同样的安全替换流程。
- **语法通顺也给语气参考**：原句没问题时，会标注「原句语法通顺」，并顺带给出更礼貌或更正式的说法（比如日语丁寧語、英语书面体）；需要给礼貌句配口语版时可在设置里开启。
- **按需解释**：对某条改写有疑问，点旁边的 `?` 或按 `⌥ + 数字` 就能查看简短原因；不点就不发请求，不额外耗 token。界面语言与 AI 解释语言可以在设置里分开选。
- **六种语言 + 完整词语高亮**：支持日语、英语、中文、韩语、法语和俄语，可自动识别或按语言开关；改动按完整词语标蓝，不折腾句末标点。
- **自带独立设置窗口**：支持 OpenAI、DeepSeek、Qwen、Gemini、Claude、Kimi 等接口以及本机／局域网模型；API 密钥默认以本机 AES-GCM 加密文件保存（`0600` 权限、排除备份，更新免输系统密码），也可在设置里一键切回 macOS 钥匙串。
- **已采纳改写历史与灵活 Anki 制卡**：仅在采纳并替换建议时写入本机 `history.json`；菜单栏「历史记录…」（`⌘Y`）采用先挑选、再制卡流程：在 **待挑选** 中勾选需要复习的句子，一键复制 Agent 指令，由 Agent 读取当前 Anki 实际安装的模板（`anki-info`），总结错因并按语言与重点匹配最合适的卡片模板（英语、日语等语法/搭配/词汇均通过 `add-note` 制卡，也支持自定义字段 TSV 导出），也支持 **在浏览器打开** 并与桌面端实时双向同步（保留纯净 `<p class="sentence">` 节点便于配合 Yomitan 查词）；若恰好为日语词条且装有 `Lapis` 模板，才可选用 `add-lapis`，Yomitan 与 Yomitan API（`127.0.0.1:19633`）均为完全可选配置（未开启时自动跳过，见 [ANKI_LAPIS_AGENT.md](docs/ANKI_LAPIS_AGENT.md)）。

## 快捷键

| 操作 | 默认快捷键 |
| --- | --- |
| 检查选区或光标所在句 | `Control + Option + J` |
| 全选输入框并检查 | `Control + Option + Shift + J` |
| 采用建议 | 点击候选或按数字键 `1–9` |
| 查看修改原因 | 点击 `?` 或按 `Option + 数字` |
| 打开润色历史 | `Command + Y` |
| 关闭卡片 | `Esc` |

## 获取与安装

### 方式一：直接下载 GitHub Actions 构建产物

每次推送到 `main` 或发布版本标签（`v*`）时，GitHub Actions 都会自动打包 `NaturalKana Helper.app`：

- 在仓库的 **Actions → Build Standalone Helper** 中下载最新构建的压缩包，或在 **Releases** 页面下载对应版本。
- 解压后把 `NaturalKana Helper.app` 放到 `~/Applications` 或 `/Applications` 即可运行。

> CI 构建采用临时签名（ad-hoc），如果后续频繁更新，macOS 可能会要求重新勾一次辅助功能／设备控制权限；想让升级一直沿用同一份系统权限，推荐用下面的方式二在本地固定证书构建。

### 方式二：本地构建

本地构建可以绑定自己的代码签名证书，之后每次更新都不需要反复重新授权。首次构建先按[固定本地签名](docs/STANDALONE_HELPER.md#fixed-local-signing)绑定证书指纹，然后运行：

```sh
bash tools/build_standalone_helper.sh
```

产物在 `.build-local/standalone/NaturalKana Helper.app`，移到 `~/Applications` 即可使用。

## 首次使用

1. 启动后应用常驻菜单栏（不占 Dock）。点菜单栏气泡图标打开 **设置**，填好模型接口和 API 密钥并开启表达建议；**登录时自动启动** 与 **全局快捷键** 可在 **设置 → 通用** 中调整，**检查更新…** 在菜单栏 **帮助 ▸** 子菜单中。
2. 允许系统文本控制权限（macOS 设置 → 隐私与安全性 → **辅助功能** / **Device Control and Data Access**）。如果更新后权限失效，运行 `zsh tools/open_standalone_permissions.command` 可快速定位应用并打开对应设置页，具体步骤见[权限说明](docs/STANDALONE_HELPER.md#permissions-after-updates)。

## 隐私与致谢

- 联网检查时，仅把当前句子（最多 200 字）、表达偏好以及命中的词库参考直接发给你自己配置的模型服务商；API 密钥默认加密保存在本机应用支持目录（`0600` 权限且排除备份），可在「设置 → 服务商」一键切换为系统钥匙串。
- 本项目基于 [NaturalKana](https://github.com/cyber917/NaturalKana) 衍生（上游基于 azooKey 与 azooKey-Desktop），完整保留原历史与开源许可，详见 [LICENSE](LICENSE)、[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 和 [上游来源](docs/UPSTREAM.md)。
