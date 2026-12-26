<p align="center"><img src="Brand/logo.svg" width="128" height="128" alt=""></p>

# Tungku：Mac 上的本地服务器，臻于完善。

[English](README.md) · 简体中文

**[下载 Mac 版](https://github.com/toselab/tungku/releases/latest/download/Tungku.dmg)** · [安装](#安装) · [你的第一个站点](#你的第一个站点) · [网站](https://www.toselab.com/tungku/)

免费 · macOS 26 或更高版本 · Apple 芯片

一款免费的开源 App，满足你全部的本地开发需要：它运行你的站点所需的 Web 服务器、语言和数据库。

Tungku 在你自己的 Mac 上运行你的站点。选一个文件夹，它就成为一个站点：有自己的 `.local` 地址，通过 HTTPS 访问，并配有它需要的 Web 服务器、语言和数据库。

- **三十多个程序：** Apache 和 nginx；PHP、Node.js、Python、Ruby、Go、Rust、Java 等；PostgreSQL、MySQL、MariaDB、MongoDB、Valkey 和 Redis。
- **多个版本并存：** 一个站点用 PHP 8.3，另一个用 8.5。Node.js、Python、Ruby、MySQL、MariaDB、PostgreSQL 和 MongoDB 也提供多个版本，服务器的每个版本都有自己的端口和自己的数据。
- **一步新建项目：** Laravel、Symfony、WordPress、Next.js、Vite、Django、Phoenix、ASP.NET Core、Deno、Go 或 Rust，也可以是空白 PHP 或静态 HTML 站点；缺少的语言会在同一次点按中安装。
- **原生 Mac App：** 一切都直接在 macOS 上运行；安装 Tungku 后不再需要别的东西。
- **保护隐私：** 没有账户，没有跟踪；在你共享站点之前，不会应答任何其他设备。
- **配合你的工具：** 终端里有 `tungku` 命令；对 AI 编程智能体，有连接方式，还有与已安装版本一致的技能，App 的每种语言各有一份。
- **六种语言：** 英语、阿拉伯语、孟加拉语、简体中文、土耳其语和印度尼西亚语，App 和使用手册都有。

<p align="center"><img src="Pictures/home.png" width="804" alt="Tungku 的“主页”：边栏里有“主页”“站点”“服务”“语言”和“工具”；三个站点中有两个正在运行，三个服务器正在运行；站点 shop 和 api 各有“停止”和“打开”按钮。"></p>

免费，采用 GPL-3.0 许可证。需要 macOS 26 或更高版本，以及搭载 Apple 芯片的 Mac。

*Tungku 在马来语和印度尼西亚语中意为炉灶：家中央的那团火。*

## 安装

Tungku 没有用 Apple Developer ID 签名，也没有经过 Apple 公证，所以第一次打开下载的副本时，macOS 会显示一条警告。这条警告不会拦住你：你只需允许这个 App 一次，此后它就能正常打开，功能完整。下面两种方式任选其一，得到的是同一个 App。

### 在终端中

```sh
curl -fsSL https://raw.githubusercontent.com/toselab/tungku/main/scripts/install.sh | sh
```

这个脚本下载最新版本，检查 App 是否完好，把它放进“应用程序”并打开。macOS 不会询问，因为在终端中下载的文件不会被标记为来自互联网。愿意的话，可以先读一读[这个脚本](scripts/install.sh)：它很短。

### 通过下载

1. 下载 [`Tungku.dmg`](https://github.com/toselab/tungku/releases/latest/download/Tungku.dmg)（始终是最新版本）并打开它。旧版本在[发布页面](https://github.com/toselab/tungku/releases)上。
2. **先**把 Tungku 拖到旁边的“应用程序”文件夹，然后推出磁盘映像。从磁盘映像或“下载”文件夹直接打开的副本无法自行更新。
3. 从“应用程序”打开 Tungku。macOS 会说它无法验证这个 App。这只表示 Apple 没有检查过它，并不表示它有问题。点按“完成”。
4. 打开“系统设置”>“隐私与安全”，向下滚动到“安全性”，在关于 Tungku 的那一行旁点按**“仍要打开”**。用密码或触控 ID 确认。

macOS 不会再次询问：此后 Tungku 可正常打开，所有功能都可使用。

## 你的第一个站点

1. **安装初始程序。** 第一个窗口“欢迎使用 Tungku”在“初始安装”下列出一组初始程序。关掉你不想要的，然后点按“安装”。在你选择之前，不会安装别的东西；每个程序都在你添加它时才下载。
2. **信任证书。** Tungku 会为你站点的 HTTPS 创建一个自己的证书颁发机构。在“主页”上，“HTTPS 证书”一行会显示“信任”：点按它，用密码或触控 ID 确认一次。该机构的密钥绝不会离开你的 Mac。
3. **允许本地网络。** macOS 会询问是否允许 Tungku 查找本地网络上的设备。请允许：`shop.local` 这样的名称正是这样广播给你自己的 Mac 的。
4. **添加站点。** 点按“新建站点”，留在“现有项目”，点按“选取”并选择你项目的文件夹，然后点按“添加站点”。项目还不存在时，“新建项目”标签页会创建一个，“从 Git”会克隆一个。
5. **打开它。** 在站点上点按“打开”：站点没有运行时 Tungku 会先启动它，然后在 `https://<名称>.local` 显示它。站点上的“停止”和“启动”会连同它的 `.env` 所指的数据库、缓存或邮件捕获工具一起停止和启动。

接下来读什么：

- 使用手册就在 App 里：“帮助”>“Tungku 帮助”会在浏览器中打开它，地址是 `https://tungku.local`。它说明如何添加各种类型的站点，以及如何使用 Tungku 安装的程序。
- “设置”>“终端与智能体”会把 `tungku` 命令和已安装的语言放进终端（“在终端中使用 Tungku 的工具”），并连接 AI 编程智能体（“允许 AI 智能体使用 Tungku”，然后“连接智能体”）。`tungku help` 会列出各个命令。
- 网站：[toselab.com/tungku](https://www.toselab.com/tungku/)。

## 更新

Tungku 会在 `updates.toselab.com` 检查新版本，并在你同意后安装。每次更新都用只有开发者持有的密钥签名，没有这个签名的文件 Tungku 会拒绝。

## 它如何工作，以及为什么

- **每个站点的地址都以 `.local` 结尾。** macOS 本来就通过自带的名称服务 Bonjour 应答 `.local` 名称，所以 Tungku 在那里广播每个站点。它不写入 `/etc/hosts`，不运行 DNS 服务器，也不会为一个名称索要管理员密码；`.test` 这样的结尾则需要其中之一。在网络上共享站点后，同一个地址在你的手机上也能用。这个结尾不能更改。
- **没有任何东西以 root 身份运行。** Web 服务器以你自己的用户身份使用端口 80 和 443，所以地址不需要端口号；在你共享站点之前，它拒绝所有不是来自这台 Mac 的访问。其他服务器都只在你的 Mac 上监听。
- **每个站点都用 HTTPS。** 这样站点在你 Mac 上的表现与上线后一致，因为 Cookie、重定向和浏览器的一些功能都依赖它。证书来自首次启动时在你的 Mac 上创建的证书颁发机构，信任它只需一次密码或触控 ID 提示。
- **程序来自官方。** 每个程序要么是官方发布的版本，要么由官方未经修改的源代码构建。安装之前，Tungku 会用一份由 Tungku 开发者签名的列表中的 SHA-256 核对每一次下载。
- **站点会启动它需要的服务。** 在站点上点按“启动”，Tungku 会读取它的 `.env`，并启动其中提到的已安装的数据库、缓存或邮件捕获工具。尚未启动的站点会显示“已停止”页面。

## 移除

“设置”>“储存空间”>**“移除全部内容”**会把 Tungku 的程序、数据和设置从你的 Mac 上移除。它会先提出导出你的数据库，取消对其证书颁发机构的信任，并从你的 shell 配置文件中删去它添加的几行。然后把 Tungku 从“应用程序”拖到废纸篓。你的项目文件夹始终不会被改动。

## 从源代码构建

需要 Xcode 27.2，运行在 macOS 26 或更高版本、搭载 Apple 芯片的 Mac 上。除了由 Xcode 获取的 [Sparkle](https://sparkle-project.org)，不需要任何第三方软件包。

```sh
scripts/test          # 引擎的测试
scripts/test-app      # App 的测试
scripts/build-app     # 构建 App 并输出其路径
```

- `App/` 是 App（SwiftUI），`Core/` 是引擎（一个没有界面的 Swift 软件包）。
- `Builds/` 中每个程序有一份构建脚本。`Builds/valkey/build.sh` 用官方的源代码构建 Valkey，并以 SHA-256 锁定；其他文件夹的做法相同。
- `Examples/` 中是一些小型测试站点，每种语言与数据库的组合各一个。

## 参与贡献

欢迎提交问题报告和补丁：见 [CONTRIBUTING.md](CONTRIBUTING.md)。也欢迎翻译：英语之外的五种语言几乎或完全没有经过母语者审读，这份中文说明也是如此；更好的措辞或一种新语言都可以通过拉取请求提交，说明在该文件的“Translating”一节。报告安全问题请见 [SECURITY.md](SECURITY.md)。

AI 编程工具参与了 Tungku 的构建。

## 许可证与商标

Copyright 2026 toselab

Tungku 是自由软件，仅以 GNU 通用公共许可证第 3 版发布，不提供任何担保。许可证和商标的条款以英文为准：见英文说明的 [Licence](README.md#licence) 和 [Trademarks](README.md#trademarks)，许可证全文在 [COPYING](COPYING)。
