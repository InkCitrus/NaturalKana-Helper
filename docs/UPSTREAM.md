# 上游来源

[首页](../README.md) · [维护方式](MAINTENANCE.md) · [第三方说明](../THIRD_PARTY_NOTICES.md)

NaturalKana Helper 是基于 [cyber917/NaturalKana](https://github.com/cyber917/NaturalKana) 的独立 macOS 润色小助手衍生版本。

适配基准为 `9edd364d502d8344d581d7602efc8ec98a199491`，完整 Git 历史保留。项目唯一的维护分支为 `main`，公开仓库为 [InkCitrus/NaturalKana-Helper](https://github.com/InkCitrus/NaturalKana-Helper)（对应本地 `origin`），原项目通过 `upstream` 远端跟踪。

## 原项目资料

- [基准版本中文 README](https://github.com/cyber917/NaturalKana/blob/9edd364d502d8344d581d7602efc8ec98a199491/README.md)
- [基准版本英文 README](https://github.com/cyber917/NaturalKana/blob/9edd364d502d8344d581d7602efc8ec98a199491/README.en.md)
- [基准版本开发说明](https://github.com/cyber917/NaturalKana/blob/9edd364d502d8344d581d7602efc8ec98a199491/docs/DEVELOPMENT.md)

自 `2.0.1` 起，当前工作树仅保留独立的 macOS 菜单栏小助手与相关工具；上游多平台输入法、补丁、Windows 客户端及离线手机键盘词库已从活跃目录移除，完整历史仍保留在 Git 提交记录与上述基准链接中。独立小助手的当前构建入口见 [STANDALONE_HELPER.md](STANDALONE_HELPER.md)。

## 许可证与第三方来源

保留 [LICENSE](../LICENSE)、[THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md) 和 [licenses/](../licenses/)（仅保留实际相关的 `azooKey-ios.txt` 与 `azooKey-Desktop.txt` MIT 许可文本）。当前发布的应用仅依赖 macOS 系统框架与 Python 3 标准库，不捆绑第三方代码库、模型权重或外部词典数据。
