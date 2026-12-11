# Cellar — macOS Homebrew GUI + Node/Python Runtime Doctor

[English](README.md)

[![Platform](https://img.shields.io/badge/macOS-14%2B-black)](https://support.apple.com/zh-cn/macos)
![Swift](https://img.shields.io/badge/Swift-5-orange)
[![Release](https://img.shields.io/github/v/release/CAfeng11/Cellar?label=release)](https://github.com/CAfeng11/Cellar/releases/latest)
[![CI](https://github.com/CAfeng11/Cellar/actions/workflows/ci.yml/badge.svg)](https://github.com/CAfeng11/Cellar/actions/workflows/ci.yml)
![License](https://img.shields.io/badge/license-MIT-green)

**用一款原生 macOS App，解释 Homebrew 更新混乱和 Node/Python PATH 冲突。**

Cellar 是一款原生 SwiftUI 菜单栏应用和完整窗口工作区。它不仅告诉你“有什么
需要处理”，还会解释终端与 GUI 环境为什么不一致、一次修复将改变什么，以及
如何验证和回滚。

<p align="center">
  <a href="docs/images/cellar-demo.gif">
    <img src="docs/images/cellar-demo.gif" alt="Cellar 仪表盘、软件包列表与 Runtime Doctor 演示" width="900">
  </a>
</p>

<p align="center"><em>10 秒真实操作：仪表盘 → 我的酒窖 → Runtime Doctor。</em></p>

## 下载

[**下载 Cellar 2.2.3 build 2 未签名预览版（Universal App）**](https://github.com/CAfeng11/Cellar/releases/latest/download/Cellar-macOS-unsigned.zip)

[**Cellar 2.2.8 build 8 未公证预览版（Universal App）**](https://github.com/CAfeng11/Cellar/releases/tag/v2.2.8-beta.1)

需要 macOS 14 或更高版本，以及现有 Homebrew 安装。Release 是同时支持 Apple
Silicon 与 Intel Mac 的 Universal App。

> 此稳定渠道预览版尚未经过 Developer ID 签名和 Apple 公证，macOS 会提示它来自身份不明的
> 开发者。把 Cellar 移到“应用程序”后，按住 Control 点按 App，选择“打开”，再确认
> “打开”。请只从本仓库下载，并核对 Release 页面提供的 SHA-256 文件。

后续仍会提供签名和公证的稳定版。现在先提供未签名预览版，让没有安装 Xcode 的用户
也能实际体验 Cellar。

## 2.2.3 build 2 更新说明

2026 年 9 月 20 日修订版沿用 `v2.2.3` 标签，已替换此前的安装包。已下载旧包的用户需要
重新下载，并使用 [Release 页面](https://github.com/CAfeng11/Cellar/releases/tag/v2.2.3)
更新后的 SHA-256 文件核验。

- Xcode 许可未接受时，界面直接显示原因、影响和处理步骤，并提供可复制命令。
  Cellar 不会自动接受许可或执行管理员命令。
- 运行时明确区分未检查、扫描中、扫描失败与成功；旧快照不再被当作当前环境正常的证明。
- Homebrew 检查失败不再显示“尚未检查”或绿色空列表。同一次失败只保留一张完整诊断卡，
  原始错误可展开查看。

验证情况：本地 87 项测试通过，GitHub macOS 14 / macOS 26 CI 通过，已安装应用的更新检查、
酒窖刷新和运行时扫描均已实机验证。完整历史见 [CHANGELOG.md](CHANGELOG.md)。

## 为什么需要 Cellar

Homebrew、版本管理器、GUI App 和登录 Shell 各自都可能“能用”，组合后却很难回答：

- 今天到底有没有值得处理的更新？
- App 实际版本、Homebrew receipt 和仓库版本为什么不同？
- 终端能找到 Node/Python，为什么 GUI App 找不到？
- 哪个 PATH 是当前事实，一次修复会影响哪里？

Cellar 不替代 Homebrew 或运行时版本管理器，而是把已有状态整理成可观察、可解释、
可验证和可回滚的本机维护流程。

## 与普通 Homebrew GUI 的区别

| | Cellar | 常见 Homebrew GUI |
|---|---|---|
| Homebrew 软件包维护 | 支持 | 支持 |
| App bundle / receipt / 仓库版本 | 分别解释 | 经常合并为一种更新状态 |
| GUI PATH / 登录 Shell PATH | 直接对比 | 通常不处理 |
| Node/Python 版本管理器诊断 | Runtime Doctor | 通常不处理 |
| 修复动作 | 显示范围、命令、验证和回滚 | 不一定 |
| 高风险环境变更 | 不静默执行 | 不一定 |

Cellar 面向希望使用 GUI、又不愿失去证据链的开发者和 Mac 高级用户。

## 核心能力

### Homebrew 维护

- 菜单栏显示普通可升级项目数量
- 快速读取 `brew outdated`，并按独立阈值执行 `brew update`
- 单项/批量升级、Formula Pin/Unpin、安装、卸载与清理
- 区分普通更新、自更新 Cask、仓库版本差异与 Homebrew receipt 差异
- 读取 Cask App bundle 实际版本，避免把 receipt 冒充当前 App 版本
- 代理、DNS、网络、端点、权限、超时、brew 缺失和 Xcode 许可错误的结构化诊断
- 耗时操作可取消，并提供操作后复核摘要

### Runtime Doctor

- 在同一工作区观察 Node 与 Python
- 对比 GUI 与登录 Shell 的 PATH、解释器和包管理器入口
- 识别 Homebrew、nvm、fnm、Volta、pyenv、conda、pipx、uv 等来源
- 汇总全局工具版本、latest 新鲜度、来源和检查时间
- 提供 Minimal Trusted PATH、Observe Only、完整 Shell 镜像和专家策略
- 高风险动作默认先显示命令、影响范围、验证和回滚方式

### 可解释状态

- 仪表盘先回答“是否需要处理”和“下一步是什么”
- “我的酒窖”解释资产状态，不把所有版本差异都称为升级
- 事件中心记录关键结果，高级日志保留原始命令输出
- 可导出诊断快照、PATH Policy、可靠性问题和修复历史

## 安全与隐私

- 不静默改写 shell 配置
- 不持久化完整环境变量、代理凭据或 registry 凭据
- 不把 Runtime 全局工具混入 Homebrew 普通升级队列
- 不把当前安装体量冒充下载大小
- GUI PATH 写入前显示影响范围和回滚命令

更多信息见[架构说明](docs/ARCHITECTURE.md)和[安全策略](SECURITY.md)。

## 当前源码版本

当前源码为 **Cellar 2.2.10 build 10**。公开预览版和稳定版下载分别为 2.2.8 build 8 和 2.2.3 build 2。

对于受支持且具有 SHA-256 校验值的 Homebrew 软件包，Cellar 保留下载断点，整包校验通过后再交给 Homebrew。下载无进展计时只累计 macOS 清醒时间。
Cask 操作需要管理员权限时，Cellar 会显示安全密码输入窗口，并在等待授权期间暂停无进展计时。

检查 Homebrew 或刷新元数据时，Cellar 会复核并隔离损坏的 Portable Ruby 缓存包，然后重试原命令。名称筛选中的纯空白输入按空筛选处理。

此前的修复保留下载取消结果，以本次 Homebrew 进程及子进程打开的文件关联进度，按 Formula 已链接 keg 比较版本，并让失败摘要同时保留早期错误与有用结尾。总体失败与已验证的部分完成继续分别记录。

此前 2.2.5 下载修复的验证：127 项测试通过，失败与跳过均为 0；Universal macOS Release 构建通过。已安装应用的实际 GUI 操作和截图验证了三项 Formula 的已链接版本与保留旧 keg。另以真实升级失败日志，在独立原生窗口中核验未修改的诊断视图；该项属于 GUI 日志回放，不能冒充日常应用中新触发的失败。

Runtime Doctor 识别版本化 Homebrew Python 与 `opt/.../libexec/bin` 通用入口。
最小可信 PATH 保持登录 Shell 选定的 Python 优先，同时保留 Node 与用户工具。
对齐后同时复核两个运行时并明确显示残余警告；不会静默切换 Shell 主解释器
或写入 shell 配置。此前 2.2.6 测试集为 136 项通过。

Formula 仓库版本包含 Homebrew revision 元数据；已链接版本与完整仓库版本一致时，
不再显示虚假的 revision 差异。保留旧 keg 与真实可升级状态继续分别展示。
2.2.7 测试集为 144 项通过。

## 从源码构建

源码构建需要 macOS 14+、Xcode 26+ 和 Homebrew。

```bash
git clone https://github.com/CAfeng11/Cellar.git
cd Cellar
./script/build_and_run.sh
```

可选模式：

```bash
./script/build_and_run.sh --verify
./script/build_and_run.sh --logs
./script/build_and_run.sh --debug
```

也可以用 Xcode 打开 `Cellar.xcodeproj`，运行共享的 `Cellar` scheme。

## 测试

```bash
./script/test.sh
```

CI 使用同一测试入口。签名、notarization 和发布流程见
[发布 Cellar](docs/RELEASING.md)。

## 参与项目

项目欢迎聚焦且可验证的贡献，尤其是 Homebrew 行为兼容性、SwiftUI 可访问性、
菜单栏体验、运行时识别、测试和文档改进。

提交前请阅读 [CONTRIBUTING.md](CONTRIBUTING.md) 和
[CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)。Bug 与功能建议请使用 Issue 模板。

Cellar 目前由个人维护。方向见 [ROADMAP.md](ROADMAP.md)，可见变更见
[CHANGELOG.md](CHANGELOG.md)。

## License

[MIT License](LICENSE)
