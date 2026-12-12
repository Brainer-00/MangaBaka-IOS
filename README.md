# EirenYu

<img src=".github/readme-images/eirenyu512.png" alt="EirenYu app icon" width="84" />

EirenYu is an independent, open-source manga tracking app for iPhone and iPad, built for [MangaBaka](https://mangabaka.org/), the manga database and tracking platform. Browse its catalogue as a guest or connect your MangaBaka account to manage your library and track what you read. EirenYu is independently maintained and has no official affiliation or endorsement.

![EirenYu manga tracker on iPhone showing reading statistics, discovery, library filters, and chapter progress](.github/readme-images/eirenyu-readme-poster-4k.webp)

## What you can do

- Browse manga, manhwa, manhua, light novels, and other formats in the MangaBaka catalogue. Explore recommendations, publisher pages, and discovery filters.
- Track chapters and volumes, update reading statuses and ratings, and see your reading statistics. Organize entries in collections and build customizable Stacks.
- Choose light or dark appearance, accent presets, list layouts, and alternate Home Screen icons. EirenYu adapts to iPhone and iPad layouts.
- Import AniList lists, MyAnimeList XML, MangaUpdates JSON, Comick CSV, or supported files and pasted titles. Review matches before saving. MangaBaka backup restore opens the service’s website.
- Export portable JSON or MyAnimeList XML to Files or Share. Set content preferences for what appears in the app and review data controls in **Settings → Privacy & Legal**.

## Install on iPhone or iPad

1. Open [EirenYu releases on GitHub](https://github.com/Brainer-00/EirenYu/releases) and check for an `EirenYu-v…-unsigned.ipa` and its matching `.sha256` file.
2. Check the downloaded IPA before signing it. Run `shasum -a 256 <ipa-file>` on macOS or `Get-FileHash -Algorithm SHA256 -LiteralPath <ipa-file>` in PowerShell, substituting the actual filename. The complete hash should match the one in the release’s checksum file. Download again if it differs.
3. Use your iOS sideloading tool to sign and install the IPA. EirenYu targets iOS and iPadOS 15 or later. Your signing tool determines device eligibility and whether you need to refresh the installation.

## Common questions

**Do I need a MangaBaka account?** Guest browsing is available. To manage your library and use personalized features, select **Sign In**. Authorize EirenYu on MangaBaka’s sign-in page using your existing account or create an account with MangaBaka.

**Does EirenYu host chapters?** EirenYu uses the MangaBaka catalogue to help you find titles and track reading. Use your chosen publisher or reading service for chapters.

**Can I import my AniList manga list?** In **Library Transfer**, choose AniList. Enter a public username or authorize an account import, then review and save selected matches to MangaBaka. AniList access is used for imports and does not sync progress back.

**I used MangaBaka iOS v1. Can I update in place?** EirenYu v2 installs separately. Keep v1 while you sign in with the same MangaBaka account and verify your server-stored library. Save any local-only data you need before removing v1. The old installation’s preferences, cache, and sign-in do not transfer.

**How do I get future updates?** Use **Settings → App Update** to check versions, read release notes, or open release history. EirenYu also checks on launch. **Get IPA** opens the eligible GitHub release. Download, verify, and sign the new IPA using your sideloading tool.

## Help and contributions

Report bugs in [GitHub Issues](https://github.com/Brainer-00/EirenYu/issues) or ask for help in the [MangaBaka Discord project thread](https://discord.com/channels/1345354242163998764/1555045381363081256). Report security issues privately. [Security policy](SECURITY.md)

See [Contributing](CONTRIBUTING.md) for build and test instructions, [Privacy](PRIVACY.md) and [Terms](TERMS.md) for account and data details, and [Attribution](ATTRIBUTION.md) for source and artwork credits. The app source uses the [Apache License 2.0](LICENSE).
