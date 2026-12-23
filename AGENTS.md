# For AI agents

Tungku is a macOS app that runs local development servers on the developer's own Mac: web servers, languages and databases, each an upstream program the app starts in the background. This file holds what an agent must know before it changes or runs anything here. [CONTRIBUTING.md](CONTRIBUTING.md) is written for the person you work for, and its rules bind you too.

## Where things are

[CONTRIBUTING.md](CONTRIBUTING.md), "How the code is laid out", names the folders. Beside those:

- `App/Localizable.xcstrings` is the one table of the app's texts in every language.
- `App/Guide.html` is the guide the app serves, and `App/Guide.<code>.html` its texts in another language.
- `App/Skill.md` is the skill the app writes for agents that use it, and `App/Skill.<code>.md` its translations.
- `scripts/` holds the commands below; `Examples/` holds the small test sites.

## Commands

| To | Run |
|---|---|
| Check the style | `scripts/lint` |
| Test the engine | `scripts/test`, or `scripts/test --filter <suite>` |
| Test the app | `scripts/test-app`, or `scripts/test-app -only-testing:AppTests/<suite>` |
| Build the app | `scripts/build-app` |
| Run the app on test ports | `scripts/run-app` |
| Bring the table of texts up to date | `scripts/build-app`, then `scripts/update-texts` |

Each prints one result line and writes its log under `.work/build/`. Run the narrowest one that covers the change. Use these scripts and not a bare `swift build` or `xcodebuild`: they choose Xcode's compiler and keep every build product under `.work/`.

## The Mac you run on is someone's working machine

- An installed Tungku may be serving the person's real sites and databases on ports 80, 443, 3306 and others. Never stop, restart or reconfigure a server you did not start, and never change or delete a database or a data folder you did not create.
- The tests and `scripts/run-app` start real servers on test ports, with their data under `.work/`. Stop only what you started. Quit a development run through its own command, `.work/run/bin/tungku quit`, which stops its servers.
- The built app opened without arguments uses the real data folder in `~/Library/Application Support/` and the real ports. Open it only through `scripts/run-app`.
- `scripts/open-app` replaces the app installed in `~/Applications`, and `scripts/install.sh` without `INSTALL_FROM` and `INSTALL_TO` does the same from the latest release. Run neither unless the person asks for it.
- No `sudo`. No edits to `/etc/hosts`, the keychain, trust settings, `~/Library/LaunchAgents` or shell profiles. When a task needs one, stop and give the person the exact command.
- A test never switches a real "Public link" on, which would put a site on the internet, and never connects a real agent: it sets `model.tunnelProgram` and `model.agentHome` to stand-ins.
- A test gives every server it could reach a test port. A server without one has its default port, where the person's real server may answer.
- Scratch files go under `.work/` and nowhere else.
- No new package, runtime, downloaded binary or build tool without the person's word.

## Rules the code keeps

- The app's name is written only in `Config/Product.xcconfig`. Keep it out of code, scripts and tests.
- A text a person reads is one literal in a SwiftUI view, or goes through `localized("…")`. Two literals joined with `+` are not looked up. A port, a version or an id goes into such a text as `\(String(n))`.
- A changed English text needs its translation in every language: `scripts/update-texts --check` counts what is missing.
- A label or a command's output changed in the app is changed in `App/Guide.html` and in every `App/Guide.<code>.html` in the same commit. A rule changed in `App/Skill.md` is changed in every `App/Skill.<code>.md`.
- A new command of `tungku` is added to `AppModel.usage` and nowhere else: the help text and the skill are made from it.
- Swift 6, the default `swift format` style, no comments that repeat the code.
- The smallest change that does the thing. Reuse what `Core/` and `App/` already have before you write something new.

## When your work becomes a pull request

- Tell the person what you ran and what failed. Never report a test you did not run as passed.
- A commit you helped write ends with your tool's "Co-Authored-By" line, and the pull request says which tool was used and for how much of the change ([CONTRIBUTING.md](CONTRIBUTING.md), "Using AI tools").
- Open no issue, pull request or comment by yourself. The person sends them, in their own words.
