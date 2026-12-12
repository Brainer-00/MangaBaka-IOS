# Contributing to EirenYu

Thanks for your interest in contributing to **EirenYu**!

EirenYu is an independent open-source manga tracking app for iPhone and iPad built for the MangaBaka database and tracking platform. [Upstream and third-party credits](ATTRIBUTION.md)

This repository is maintained by [Brainer-00](https://github.com/Brainer-00) and contributors. It focuses on a native-feeling iPhone/iPad experience, iOS compatibility, sideloading, release tooling, privacy-conscious account integration, documentation.

EirenYu is not an official MangaBaka release and has no official affiliation or endorsement.

## Project documents

Contributors should review the policies relevant to their change:

- [Privacy](PRIVACY.md)
- [Security](SECURITY.md)
- [Attribution & Data Sources](ATTRIBUTION.md)
- [Terms of Use](TERMS.md)

## Issues and feature requests

If you find a bug or have an idea for the iOS project, please open an issue at:

https://github.com/Brainer-00/EirenYu/issues

Before opening a new issue, please check whether a similar issue already exists.

When reporting a bug, include as much useful information as possible, such as:

- iOS version
- iPhone/iPad model
- EirenYu version
- installation method
- steps to reproduce the problem
- screenshots or logs when relevant

## Code contributions

### Mobile editors and keyboard focus

Use `GuardedDraggableSheet` for editable mobile bottom sheets. Connect its scroll controller to the primary scroll view and route the handle, downward drag, Back, and Cancel through the editor's dismissal policy. Disable native route dragging on guarded sheets. Keep compact forms at a suitable height, account for keyboard insets, and confirm discard for pending edits. Successful writes close through the editor's own completion path, with its account and in-flight checks.

Immediate-choice sheets can use Material's native drag handle. Keep date pickers, confirmation dialogs, and full-screen routes on their existing presentation paths. For Stacks and future collection editors, reuse the guarded sheet and contextual header search. Keep input accessories inside a `TextFieldTapRegion` so tapping them preserves editing behavior.

Pull requests are welcome.

If you want to work on an existing issue, leaving a comment first is encouraged so contributors do not accidentally duplicate work.

Please keep pull requests focused on one change or closely related group of changes.

## Project scope

The public app targets iPhone and iPad.

Useful contributions include:

- iOS-specific bug fixes
- sideloading improvements
- GitHub Actions and IPA build improvements
- AltStore and SideStore support
- authentication and deep-link handling
- iOS UI or platform compatibility fixes
- documentation
- testing
- maintaining compatibility with the MangaBaka API

Changes to shared Flutter code are also welcome when they are required for the iOS application or preserve compatibility with the services it uses.

## Prerequisites

The project is built with:

- [Flutter](https://flutter.dev/)
- [Dart](https://dart.dev/)

For local iOS builds, macOS with Xcode is required.

You can use any editor that supports Flutter development.

## Local setup

Clone the repository:

```sh
git clone https://github.com/Brainer-00/EirenYu.git
cd EirenYu
```

Install Flutter dependencies:

```sh
flutter pub get
```

The application expects a `.env` file, but real `.env` files and private variants are intentionally excluded from Git.

Create one from the provided example.

### macOS / Linux

```sh
cp .env.example .env
```

### PowerShell

```powershell
Copy-Item .env.example .env
```

An empty client ID is sufficient for builds that do not require MangaBaka account login.

OAuth login requires a valid MangaBaka OAuth client configuration. EirenYu uses a native/public OAuth client model, and a client secret must not be embedded in the app, repository, IPA, or environment file. Client IDs are configuration values and are not passwords.

Never commit:

- OAuth access, refresh, or ID tokens
- client secrets
- Apple IDs, passwords, app-specific passwords, or session credentials
- signing keys, private keys, or certificates
- provisioning profiles containing private distribution information
- private `.env` variants

If a secret is committed, treat it as compromised and rotate or revoke it; removing it from the latest file is not sufficient.

## Building for iOS

A normal local Flutter iOS build can be started with:

```sh
flutter build ios --release --no-codesign
```

This repository also contains GitHub Actions automation for generating an unsigned IPA suitable for sideloading.

## Testing

Before submitting a pull request, please test the affected functionality where possible.

For iOS-specific changes, testing on a physical iPhone or iPad is preferred when the feature cannot be fully validated in the simulator.

Also run:

```sh
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
```

when your change affects code covered by the Flutter test suite.

### Detailed editor layout

Use Edit Library Entry as the layout reference for Library, My Lists, Stacks,
bulk forms, and future Browse and Profile editors. Give the body one 20-point
horizontal inset. Use `DetailedEditorField` for labels above controls, with a
6-point label gap. Leave 12 points between fields and use the shared
`detailedEditorDecoration` for text insets, field corners, and focus and error
states. Align labels, entered and placeholder text, helpers, and counters to the
same text inset.

Use `LibraryNotesEditor` for Markdown and pass the field's actual label for
descriptions and entry notes. Align its Write and Preview controls, toolbar,
text, and counter. Keep visibility and rating labels explicit, and let paired
fields and actions wrap or stack when space or large text requires it.

Keep short forms content-sized and long forms bounded and scrollable. Center the
handle, account for the safe area and keyboard, and use the shared guarded sheet
for dismissal. Check a compact phone, a tablet, and large text with the keyboard
visible before accepting layout changes.

## Pull requests

When opening a pull request:

- explain what the change does
- explain why the change is needed
- mention any related issue
- include screenshots for visible UI changes
- mention how you tested the change
- avoid including unrelated formatting or generated-file changes

## Translations

EirenYu’s localized app strings live in `assets/lang/`.

Translation changes should preserve the existing structure and keys.

English is the source and fallback language. Translations may lag newer English
strings, and missing keys intentionally fall back to English in the application.
Contributors are welcome to update translations, but should preserve existing
keys and file structure and avoid unrelated machine-generated rewrites.

## License

EirenYu is distributed under the Apache License 2.0 in accordance with the license of the upstream MangaBaka App.

By contributing code to this repository, you agree that your contribution may be distributed under the repository's license.
