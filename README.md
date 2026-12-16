# Codex 代理启动器

**Codex Proxy Launcher for macOS** · [下载安装包](https://github.com/Li-Chuangqi/codex-proxy-launcher/releases/latest) · [English](#english) · [MIT](LICENSE)

当浏览器能打开 ChatGPT，Codex 却反复显示“正在重新连接”时，可以用它检查两条连接。启动器按 macOS 的代理设置分别测试 ChatGPT 云端和 Codex 对话，握手通过后再打开桌面客户端。

<p align="center"><img src="docs/launcher.png" alt="启动器窗口示例，显示系统代理、ChatGPT 云端和 Codex 对话的检测结果" width="470"></p>

## 使用

1. 准备一台运行 macOS 14 或更高版本的 Mac。安装[带 Codex 的 ChatGPT 桌面版](https://chatgpt.com/download/)并完成登录。
2. 在 [Releases](https://github.com/Li-Chuangqi/codex-proxy-launcher/releases/latest) 下载名称以 `Codex-AutoProxy-` 开头的 ZIP。解压后将其中的 App 拖入“应用程序”。
3. 启用平时使用的网络连接，打开 **Codex 代理启动器**。无需填写代理地址或端口。
4. 如果 ChatGPT 已在运行，可直接返回原窗口。要切换到新代理，请先保存工作，再选择“应用设置并重启…”。
5. 切换网络或代理端口后重新打开启动器。可以把它固定在程序坞。

安装包包含 Apple 芯片和 Intel 两种架构。实机验证环境为 Apple 芯片、macOS 27。其他环境的运行情况仍需验证。发行包采用本地临时签名，未经 Apple 公证，macOS 可能阻止打开。请参阅 [Apple 的说明](https://support.apple.com/zh-cn/102445)，也可以从下方源码自行构建。

## 连接方式

| 系统设置 | 启动时的处理 |
| --- | --- |
| HTTP 或 HTTPS 代理 | 读取主机和端口，验证 HTTP CONNECT。仅配置 HTTP 时也会测试其隧道能力 |
| SOCKS5 | 通过 macOS Network 框架和临时本机适配进程连接 |
| PAC 自动代理配置 | 由 macOS 对两个目标地址分别求值，在规则提供的候选路线中尝试 |
| 例外名单 | 按 macOS 对目标地址的判断选择代理或直连 |
| 无显式代理 | 验证当前网络的直连或系统隧道 |

启动前先验证云端接口的 TLS 连通性，再运行客户端内置的 `codex doctor --network-only`，要求对话 WebSocket 握手成功。启动后通过当前桌面日志检查云端连接。预检失败时会保留原窗口。

该工具依赖客户端的命令、安装结构和日志格式。登录过期、服务故障或代理不允许 WebSocket 都可能导致检查失败。代理若需要独立认证，请先在自己的代理软件中完成。浏览器扩展的私有代理设置无法通过 macOS 系统代理接口读取。更多排查建议见 [OpenAI 网络说明](https://help.openai.com/en/articles/9247338-network-recommendations-for-chatgpt-errors-on-web-and-apps)。

## 作用范围与隐私

- 只向新启动的 ChatGPT 和子进程传递代理变量，包括其中运行的部分工具。不会改动 macOS 网络设置、终端配置或 Codex 配置文件。
- 启动器不扫描端口，不读取账号令牌。网络检查调用已安装的 ChatGPT 自带组件。它会读取本机最近的桌面日志尾部来判断连接状态，并在应用偏好中保存进程号和路线摘要。
- 普通 HTTP 代理无需后台助手。SOCKS5、PAC 或分流模式可能启用临时适配进程，仅绑定本机回环地址的随机端口，使用每次启动生成的授权信息。它转发目标端口为 443 的域名 CONNECT 请求，不解密 TLS。其他 HTTPS 端口和 IP 字面地址可能无法通过此适配进程。
- 退出 ChatGPT 后临时适配进程随之退出。停用时直接打开原版 ChatGPT 即可。没有开机启动项。

## 从源码构建

需要 macOS、带 macOS 14 或更高版本 SDK 的 Xcode Command Line Tools、Swift 和 Python 3。运行测试需要 macOS 的 PAC 解析服务。项目不依赖第三方 Swift 包。

```sh
git clone https://github.com/Li-Chuangqi/codex-proxy-launcher.git
cd codex-proxy-launcher
make test
make release
```

产物在 `dist/`。构建脚本会运行规则测试、生成图标、编译两种架构、执行本地签名并验证解压后的程序。下载发行包和同一版本的 `SHA256SUMS.txt` 后，在下载目录运行以下命令核对校验值。

```sh
shasum -a 256 -c SHA256SUMS.txt
```

在“应用程序”中安装后，可执行只检查模式。它会进行实际网络测试，不会启动或重启 ChatGPT。

```sh
"/Applications/Codex 代理启动器.app/Contents/MacOS/CodexProxyLauncher" --check
```

## English

This independent macOS launcher reads system proxy settings and tests ChatGPT cloud connectivity and the Codex WebSocket handshake before launching ChatGPT. It supports HTTP CONNECT, SOCKS5, PAC and direct connections. Check again after switching networks. Restarting an existing ChatGPT session always requires confirmation.

Download the universal ZIP from [Releases](https://github.com/Li-Chuangqi/codex-proxy-launcher/releases/latest). Requires macOS 14 or later and a signed-in ChatGPT desktop client with Codex. The interface is in Chinese. Builds are ad hoc signed and have not been notarized by Apple. Use `make test` and `make release` to build locally.

## 作者与许可

1. **Codex**（OpenAI AI 编程助手）负责设计、代码、测试与发布准备。
2. **[Li-Chuangqi](https://github.com/Li-Chuangqi)** 发起项目，提出需求、提供反馈并维护仓库。

独立社区项目，与 OpenAI 无官方隶属关系。[作者说明](AUTHORS.md) · [MIT 许可证](LICENSE)
