<p align="center"><img src="Brand/logo.svg" width="128" height="128" alt=""></p>

# Tungku: local servers for Mac, perfected.

English · [简体中文](README.zh-Hans.md)

**[Download for Mac](https://github.com/toselab/tungku/releases/latest/download/Tungku.dmg)** · [Install](#install) · [Your first site](#your-first-site) · [Website](https://www.toselab.com/tungku/)

Free · macOS 26 or later · Apple silicon

One free, open-source app for all your local development: it runs the web servers, languages and databases your sites need.

Tungku runs your sites on your own Mac. Pick a folder and it becomes a site at its own `.local` address, over HTTPS, with the web server, language and database it needs.

- **More than thirty programs:** Apache and nginx; PHP, Node.js, Python, Ruby, Go, Rust, Java and more; PostgreSQL, MySQL, MariaDB, MongoDB, Valkey and Redis.
- **Several versions side by side:** one site on PHP 8.3, the next on 8.5. Node.js, Python, Ruby, MySQL, MariaDB, PostgreSQL and MongoDB come in several versions too, and each version of a server has its own port and its own data.
- **New projects in one step:** Laravel, Symfony, WordPress, Next.js, Vite, Django, Phoenix, ASP.NET Core, Deno, Go or Rust, or an empty PHP or static HTML site, with a missing language installed on the same click.
- **A native Mac app:** everything runs directly on macOS; install Tungku and you need nothing else.
- **Private:** no account, no tracking, and nothing answers another device until you share a site.
- **Ready for your tools:** a `tungku` command for the Terminal, and for AI coding agents a connection and a skill that matches the installed version, in each of the app's languages.
- **In six languages:** English, Arabic, Bangla, Simplified Chinese, Turkish and Indonesian, the app and its guide.

<p align="center"><img src="Pictures/home.png" width="804" alt="Tungku's Home page: a sidebar with Home, Sites, Services, Languages and Tools; two of three sites running and three servers running; the sites shop and api, each with Stop and Open."></p>

Free under GPL-3.0. Needs macOS 26 or later on a Mac with Apple silicon.

*Tungku is the Malay and Indonesian word for hearth: the fire at the centre of a home.*

## Install

Tungku is not signed with an Apple Developer ID and not notarized by Apple, so macOS shows a warning the first time a downloaded copy is opened. The warning does not stop you: you allow the app once, and from then on it opens and works in full. Pick one of the two ways; both give you the same app.

### In Terminal

```sh
curl -fsSL https://raw.githubusercontent.com/toselab/tungku/main/scripts/install.sh | sh
```

The script downloads the latest release, checks that the app is intact, puts it in Applications and opens it. macOS asks nothing, because a download made in Terminal is not marked as coming from the internet. Read [the script](scripts/install.sh) first if you like: it is short.

### By download

1. Download [`Tungku.dmg`](https://github.com/toselab/tungku/releases/latest/download/Tungku.dmg), which is always the newest version, and open it. Older versions are on the [releases page](https://github.com/toselab/tungku/releases).
2. Drag Tungku onto the Applications folder beside it **first**, then eject the disk image. A copy opened from the disk image or from Downloads cannot update itself.
3. Open Tungku from Applications. macOS says it could not verify the app. This means Apple has not checked it, not that something is wrong with it. Choose Done.
4. Open System Settings, Privacy & Security, scroll down to Security and choose **Open Anyway** beside the line about Tungku. Confirm with your password or Touch ID.

macOS does not ask again: Tungku opens normally from then on, and nothing in it is held back.

## Your first site

1. **Install what you start with.** The first window, Welcome to Tungku, lists a starting set under Start With. Switch off what you do not want and click Install. Nothing else is installed until you choose it, and each program is downloaded when you add it.
2. **Trust the certificate.** Tungku makes a certificate authority of its own for HTTPS on your sites. On Home, the line HTTPS certificate shows Trust: click it and confirm once with your password or Touch ID. The authority's key never leaves your Mac.
3. **Allow the local network.** macOS asks to let Tungku find devices on your local network. Allow it: this is how names such as `shop.local` are announced to your own Mac.
4. **Add a site.** Click New Site, stay on Existing Project, click Choose and pick your project's folder, then Add Site. For a project that does not exist yet, the tab New Project makes one, and From Git clones one.
5. **Open it.** Click Open on the site: Tungku starts it if it is not running and shows it at `https://<name>.local`. Stop and Start on a site stop and start it with the database, cache or mail catcher its `.env` names.

Where to read on:

- The guide is in the app: Help > Tungku Help opens it in your browser, at `https://tungku.local`. It shows how to add a site of each kind and how to use what Tungku installs.
- Settings > Terminal & Agents puts the `tungku` command and the installed languages into Terminal ("Use Tungku's tools in Terminal") and connects AI coding agents ("Let AI agents use Tungku", then Connect an Agent). `tungku help` lists the commands.
- The website: [toselab.com/tungku](https://www.toselab.com/tungku/).

## Updates

Tungku checks `updates.toselab.com` for a new version and installs it when you agree. Every update is signed with a key that only the maker holds, and Tungku refuses a file that is not.

## How it works, and why

- **Every site's address ends in `.local`.** macOS already answers `.local` names through its own name service, Bonjour, so Tungku announces each site there. Nothing is written to `/etc/hosts`, no DNS server runs, and no administrator password is asked for a name; an ending such as `.test` needs one of those. The same address works on your phone once you share the site on your network. The ending cannot be changed.
- **Nothing runs as root.** The web server takes ports 80 and 443 as your own user, so an address needs no port number, and it refuses every caller that is not your Mac until you share a site. Every other server listens on your Mac only.
- **HTTPS on every site.** A site then behaves on your Mac as it will in production, where cookies, redirects and browser features depend on it. The certificates come from an authority made on your Mac at the first start, and trusting it takes one password or Touch ID prompt.
- **Programs come from their makers.** Each one is its maker's own release or a build from its maker's unmodified source. Tungku checks every download against a SHA-256 from a list signed by Tungku's maker before it installs it.
- **A site starts what it needs.** Start on a site reads its `.env` and starts the installed database, cache or mail catcher it names. A site you have not started answers with a "stopped" page.

## Remove

Settings > Storage > **Remove Everything** takes Tungku's programs, data and settings off your Mac. It offers to export your databases first, ends the trust in its certificate authority and takes its lines out of your shell's profile. Then drag Tungku from Applications to the Trash. Your project folders are never touched.

## Build from source

Needs Xcode 27.2 on macOS 26 or later, on Apple silicon. No third-party package is needed besides [Sparkle](https://sparkle-project.org), which Xcode fetches.

```sh
scripts/test          # the engine's tests
scripts/test-app      # the app's tests
scripts/build-app     # builds the app and prints its path
```

- `App/` is the app (SwiftUI), `Core/` the engine (a Swift package with no UI).
- `Builds/` holds one recipe per program. `Builds/valkey/build.sh` builds Valkey from its maker's source, pinned by SHA-256; the other folders work the same way.
- `Examples/` holds small test sites, one per combination of language and database.

## Contributing

Bug reports and patches are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md). So are translations: the five beside English have had little or no reading by people who speak them, and a better wording or a new language is a pull request, described there under "Translating". To report a security problem, see [SECURITY.md](SECURITY.md).

AI coding tools helped build Tungku.

## Licence

Copyright 2026 toselab

Tungku is free software: you can redistribute it and modify it under the terms of the GNU General Public License, version 3 only, as published by the Free Software Foundation. It is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. The full text is in [COPYING](COPYING).

The programs Tungku installs are not part of Tungku. Each one is its maker's work under its maker's licence, and each installed program carries that licence in its `LICENSES` folder. The files Tungku writes into your own projects and beside the tools it runs (configuration files, a `.tungku.json`, launchers) are yours to use as you like.

The makers' marks in `App/Assets.xcassets` and `App/Marks.json` come from [Simple Icons](https://simpleicons.org) and are not under Tungku's licence: each belongs to its owner, and some carry a licence of their own, listed in the app under About Tungku.

## Trademarks

All product names, logos and brands shown in this app belong to their owners and are used only to identify the software this app installs and runs. This app is an independent project: it is not affiliated with, endorsed by, sponsored by or certified by any of them, and the licence of this app's code grants no right to their trademarks. The programs it offers are their makers' releases or builds from their makers' unmodified source, and where a file was left out or changed the program's page says so.

- Redis is a registered trademark of Redis Ltd. Any rights therein are reserved to Redis Ltd. Any use by Tungku is for referential purposes only and does not indicate any sponsorship, endorsement or affiliation between Redis and Tungku. Tungku offers Redis® built from its maker's unpatched source under the GNU Affero General Public License, version 3, and is not endorsed, supported or certified by Redis.
- Oracle, Java, MySQL, and NetSuite are registered trademarks of Oracle and/or its affiliates. Other names may be trademarks of their respective owners. The Java that Tungku offers is Eclipse Temurin.
- Apache, Apache HTTP Server and the Apache logo are trademarks of The Apache Software Foundation.
- NGINX is a registered trademark of F5, Inc. RustFS is a trademark of RustFS, Inc. Typesense® is a registered trademark of Typesense, Inc. Elixir and the Elixir logo are registered trademarks of The Elixir Team. Node.js is a trademark of the OpenJS Foundation.
