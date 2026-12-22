# Contributing

Thanks for wanting to make Remote Mac better. Bug reports, fixes, translations and ideas are all welcome.

## Before you start

- For anything larger than a small fix, open an issue first so we can agree on the approach.
- Security problems go to [SECURITY.md](SECURITY.md), not to a public issue.

## Setting up

You need a Mac with macOS 26 and Xcode 26 (Swift 6.2). [docs/building.md](docs/building.md) covers building the Mac
app, the iOS app and the servers.

```bash
swift test
cd relay && python3 -m unittest test_relay
cd accounts && python3 -m unittest test_accounts
cd site && python3 -m unittest test_build
```

All of them must pass before a pull request is merged. The relay, the account service and the site use only the
Python standard library.

## How the code is written

- **Tests first.** A change in behaviour comes with a test that failed before it. Tests run against real code;
  sockets are real too in `Tests/EndToEndTests`.
- **English** for code, identifiers, comments and documentation.
- **Comments say why**, in plain sentences, and only where the code cannot say it itself.
- **No emoji in the interface.** Icons are drawn (SF Symbols or the app's own marks).
- **Small, focused files.** Each file has one job; put a new job in a new file.

## Texts and languages

Texts in the apps are looked up with `L("…")`. The key is the English text as written, and
`Localization/<language>.lproj/Localizable.strings` holds every language's version, English included.

When you add or change a text:

1. Write it in the code in English, as `L("English text")`. Values filled in at run time go in as interpolations:
   `L("\(name) wants to connect")` becomes the key `%@ wants to connect`.
2. Add the same key with its translation to all eleven `Localizable.strings` files.
   `python3 scripts/localization-keys.py` prints every key the code looks up.
3. `swift test --filter LocalizationTables` checks that no language lacks a key, that no table keeps an unused one,
   and that every translation has the same placeholders as its source.

A translation may reorder what is filled in with positional placeholders such as `%2$@ %1$@`.

Fixes to existing translations are very welcome; please say which language you speak natively.

## Commits and pull requests

- One topic per pull request, with a description of what changes for the person using the app.
- Commit messages are short and in the imperative or descriptive mood, for example
  `Keep the keyboard bar above the picture when it slides`.
- Screenshots or a short recording help for anything visible.

By contributing you agree that your contribution is licensed under the [MIT License](LICENSE).
