---
name: {skill}
description: Runs and manages the local development sites, web server, databases, caches and language versions on this Mac with {app}. Use when a project folder should be served at an https .local address, needs a database, PHP, Node.js or another language version, when a service has to be started or stopped, or when a local site does not answer and its log is wanted.
metadata:
  version: "{version}"
  language: "{language}"
  written-by: "{app} {version}, again each time it opens"
---

# {app} {version}

{app} serves project folders of this Mac as sites at `https://<name>.local` and runs the web server, the databases, the caches and the language versions they use.

This file is in English (`{language}`) and belongs to {app} {version}. {app} writes it again each time it opens, so a change made here is lost. To keep your own version, copy this folder under another name and change the `name` in the copy.

## How to reach {app}

- With the MCP server `{command}` connected, use its tools: `status`, `start`, `stop`, `logs`, `databases`, `database_create`, `site_add`, `site_new`, `install`.
- Otherwise use the command `{command}`. When the shell does not find it, it is `"{bin}/{command}"` (the path has a space: keep the quotes).
- `{command} check`, `{command} list` and `{command} help` work without the app. Everything else is answered by the running app: at "{app} is not running", ask the person to open {app}.
- What a person reads about all of this is the guide, `{guide}`, while the web server runs.
- Answer the person in the language they write in. The commands, the tools and the names that `status` prints stay as they are, in English.

## Rules

1. Look before you change anything: `status` lists the sites with their addresses and folders, and the services with their ports and whether each runs. Name a site or a service as `status` prints it, such as `mysql-8.4`.
2. Never remove anything and never quit the app for the person: `site remove`, `remove`, `update` and `quit` are run only when the person asked for exactly that in this conversation.
3. An install asks the person in the window of {app} each time, and the person may say no. Do not ask twice for the same program; say what was refused.
4. A refusal names a switch in the Settings of {app}, under Terminal & Agents. Tell the person which switch; do not reach the same end another way.
5. Do not write into the data folder of {app} (server configuration, certificates, database files): {app} writes those files again. A site is changed with the `site` commands and through the project's own `.env`.
6. Nothing here needs `sudo`. Do not install a second web server, database or language with Homebrew or Docker for a project {app} serves, unless the person asks for it.
7. A site answers on this Mac only. Sharing it on the network and a public link are switches in the window, and only the person turns them on.

## What to know

- A site is started together with the services its `.env` names by their ports. A site that is not started answers 503 with a page that says it is stopped: start the site with `{command} start <site>`; the web server needs no restart.
- A site's own commands (a development server, a queue worker) run only while the site is started.
- Every site is on HTTPS with the certificate of {app}. A certificate warning in a browser on this Mac means the person has not trusted it yet: `{command} check` says so, and the person trusts it in the window.
- The PHP version is chosen per site: `{command} use php <line>` in the project folder.
- Mail a site sends is caught and never leaves this Mac: `{command} mail` opens it.
- `{command} site setup <site>` installs the packages and builds what a cloned project still needs.

## Usual tasks

| Task | Steps |
|---|---|
| Serve this project | `site add <folder> [name]`, then `status` for its address, then `open <site>` |
| Start a new project | `site new <framework> <name>` makes it in the projects folder and prints its address and folder; `site new` alone prints the frameworks |
| The site does not answer | `status`; `start <site>` when it is stopped; `logs <site>`; `logs` of the service it uses; `check` |
| The project needs a database | `db list`; `db create <name> [server]`; then write the name and the server's port from `status` into the project's `.env` |
| A language or a server is missing | `install <name> [line]`, such as `install php 8.4`; the person is asked |
| Another PHP version for one site | `use php <line>` in its folder |

## Commands of {app} {version}

```
{commands}
```
