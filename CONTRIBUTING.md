# Contributing

Bug reports and patches are welcome.

## Reports

Open an issue. Say what you did, what you expected and what happened, with the version of Tungku and of macOS. The Logs page and Settings, Check Setup usually show the cause: paste what they say. Leave passwords and the names of private sites out.

A security problem goes through [SECURITY.md](SECURITY.md), not through an issue.

## Patches

- For anything larger, open an issue first; there is no promise a patch is accepted.
- Contributions are offered under the MIT licence. By opening a pull request you say that the change is your own work and that you offer it under the MIT licence; Tungku as a whole stays under GPL-3.0 only.
- Keep a patch to one thing, and as small as the thing allows.
- Run `scripts/lint`, `scripts/test` and, for a change to the window, `scripts/test-app` before you send it.

## Using AI tools

Tungku is built with the help of Claude Code, and its commits say so with a "Co-Authored-By" line. A patch made with an AI tool is welcome on the same terms:

- Say in the pull request which tool you used and for how much of the change.
- Understand every line you send, and be able to explain it without the tool.
- Run the tests yourself before you send it.
- Write the issue or the pull request in your own words, and keep it short.
- Point your agent at [AGENTS.md](AGENTS.md): it holds what an agent must know before it runs anything here.

## Translating

Tungku ships in English, Arabic, Bangla, Simplified Chinese, Turkish and Indonesian. A better wording in one of them, or a new language, is welcome as a pull request. The command's answers and the tools for AI agents stay English, since scripts and agents read them; the skill that tells an agent how to use them is translated.

The texts are in four places:

| What | Where | How |
|---|---|---|
| Every text of the app | `App/Localizable.xcstrings`, one table | Open it in Xcode (a column per language; the plus button adds one), or edit it as the JSON it is: under each English text, `localizations` > your language's code > `stringUnit` > `value` |
| The guide | `App/Guide.<code>.html`, one file per language | A copy of what stands between `<!--texts-->` and `<!--/texts-->` in `App/Guide.html`, translated. A language without this file shows the English guide, so the app's texts can come first |
| The skill for AI agents | `App/Skill.<code>.md`, one file per language | `App/Skill.md` translated line for line. The description stays one line without a colon followed by a space. A language without this file gets the English skill |
| The README | `README.<code>.md`, beside the English one | `README.md` translated part for part, with its links, code and commands as they are. "Licence" and "Trademarks" stay English and are linked. Simplified Chinese has one so far |

Rules a translation keeps:

- `%@` and `%lld` stand for a name or a number put in when the text is shown: keep each one; write `%1$@`, `%2$@` when their order changes. `{name}`, `{address}` and the like are kept as they are.
- Names of programs, commands, paths and addresses are not translated.
- A button, menu or tab named inside a sentence, and every bold label of the guide, reads exactly as that button's own text in the table.
- In the guide, tags, `id`s, classes, links and every `<pre>` block stay as they are; only what a person reads changes.
- In the skill, everything between backticks and in braces and the block of commands at its end stay as they are, and every rule keeps its full strength: "never" stays "never".

For a new language, also add its code and its own name to `AppModel.languages` in `App/AppModel.swift`: Settings and the guide's language list are made from it.

Before you send it:

- `scripts/build-app`, then `scripts/update-texts --check`: it lists a text that lacks your language or lost a marker.
- `scripts/test-app -only-testing:AppTests/GuideTests`: it compares your guide's structure and bold labels with the English guide and the table.
- `scripts/test-app "-only-testing:AppTests/AppTests/theSkillForAgentsIsWrittenInEveryLanguageWithTheVersionAndEveryCommand()"`: it compares your skill, line by line, with the English one.
- Try it: `defaults write com.toselab.tungku language <code>` and open the app again, or choose the language in Settings, General.

A translation is read by a second speaker of the language before it is merged; say in the pull request if you know one.

## How the code is laid out

- `Core/` is the engine, a Swift package with no UI. Its tests are in `Core/Tests`.
- `App/` is the app, in SwiftUI. Its tests are in `AppTests/` and run inside a copy of the app that shows no window.
- `Config/Product.xcconfig` is the only place for the app's name, bundle id and version. The code derives the rest: keep the name out of code and tests.
- `Builds/` holds one recipe per program. A new version is a new pin (the address and its SHA-256) and a passing run of the recipe's own test.

## House rules for code

- Swift 6, default `swift format` style, no third-party package without a discussion first.
- No comments that repeat the code. Names carry the meaning.
- The tests start real servers on test ports and never touch a server they did not start.
