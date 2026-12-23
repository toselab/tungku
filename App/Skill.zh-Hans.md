---
name: {skill}
description: 用 {app} 在这台 Mac 上运行和管理本地开发环境，包括站点、Web 服务器、数据库、缓存和语言版本。当需要通过 https 的 .local 地址访问项目文件夹，项目需要数据库、PHP、Node.js 或其他语言版本，需要启动或停止某个服务，或者本地站点打不开、需要查看它的日志时使用。
metadata:
  version: "{version}"
  language: "{language}"
  written-by: "{app} {version}，每次打开时重新写入"
---

# {app} {version}

{app} 把这台 Mac 上的项目文件夹作为站点提供在 `https://<name>.local`，并运行它们使用的 Web 服务器、数据库、缓存和语言版本。

本文件为简体中文（`{language}`），属于 {app} {version}。{app} 每次打开时都会重新写入它，所以在这里做的更改会丢失。要保留你自己的版本，请把这个文件夹拷贝为另一个名称，并修改副本中的 `name`。

## 如何使用 {app}

- 如果已连接 MCP 服务器 `{command}`，使用它的工具：`status`、`start`、`stop`、`logs`、`databases`、`database_create`、`site_add`、`site_new`、`install`。
- 否则使用命令 `{command}`。如果 shell 找不到它，它位于 `"{bin}/{command}"`（路径中有空格：保留引号）。
- `{command} check`、`{command} list` 和 `{command} help` 不需要 App 也能运行。其他命令都由正在运行的 App 应答：遇到 "{app} is not running" 时，请用户打开 {app}。
- 用户阅读的有关这一切的说明是使用手册 `{guide}`，在 Web 服务器运行时可用。
- 用用户写作的语言回答用户。命令、工具以及 `status` 输出的名称保持原样，即英文。

## 规则

1. 更改任何内容之前先查看：`status` 列出各站点及其地址和文件夹，以及各服务及其端口和是否在运行。按 `status` 输出的名称称呼站点或服务，例如 `mysql-8.4`。
2. 绝不替用户移除任何内容，也绝不替用户退出 App：只有当用户在本次对话中明确要求时，才运行 `site remove`、`remove`、`update` 和 `quit`。
3. 每次安装都会在 {app} 的窗口中询问用户，用户可能会拒绝。不要为同一个程序询问第二次；说明被拒绝的是什么。
4. 拒绝信息会指出 {app} 的“设置”中“终端与智能体”下的一个开关。告诉用户是哪个开关；不要用其他方式达到同样的目的。
5. 不要写入 {app} 的数据文件夹（服务器配置、证书、数据库文件）：{app} 会重新写入这些文件。通过 `site` 命令和项目自己的 `.env` 更改站点。
6. 这里的任何操作都不需要 `sudo`。不要为 {app} 提供的项目用 Homebrew 或 Docker 安装第二个 Web 服务器、数据库或语言，除非用户要求。
7. 站点只在这台 Mac 上响应。在网络上共享站点和公开链接是窗口中的开关，只能由用户打开。

## 须知

- 站点启动时，会一起启动其 `.env` 中按端口指定的服务。未启动的站点会以 503 和一个说明它已停止的页面响应：用 `{command} start <site>` 启动该站点；Web 服务器无需重启。
- 站点自己的命令（开发服务器、队列 worker）只在站点启动时运行。
- 每个站点都通过 HTTPS 提供，使用 {app} 的证书。这台 Mac 上的浏览器出现证书警告，说明用户尚未信任它：`{command} check` 会指出这一点，用户在窗口中信任它。
- PHP 版本按站点选择：在项目文件夹中运行 `{command} use php <line>`。
- 站点发送的邮件会被拦截，绝不会离开这台 Mac：`{command} mail` 会打开它们。
- `{command} site setup <site>` 会安装依赖包并构建克隆下来的项目还需要的内容。

## 常见任务

| 任务 | 步骤 |
|---|---|
| 提供这个项目 | `site add <folder> [name]`，然后用 `status` 查看它的地址，再运行 `open <site>` |
| 新建项目 | `site new <framework> <name>` 会在项目文件夹中创建它，并打印它的地址和文件夹；单独运行 `site new` 会打印框架名称 |
| 站点无法访问 | `status`；站点已停止时运行 `start <site>`；`logs <site>`；它使用的服务的 `logs`；`check` |
| 项目需要数据库 | `db list`；`db create <name> [server]`；然后把数据库名称和 `status` 中服务器的端口写入项目的 `.env` |
| 缺少某种语言或服务器 | `install <name> [line]`，例如 `install php 8.4`；会询问用户 |
| 为某个站点使用另一个 PHP 版本 | 在其文件夹中运行 `use php <line>` |

## {app} {version} 的命令

```
{commands}
```
