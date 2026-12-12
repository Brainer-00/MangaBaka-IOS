# Attribution & Data Sources

## MangaBaka iOS project

MangaBaka iOS is independently maintained by [Brainer-00](https://github.com/Brainer-00) and project contributors. It is not an official MangaBaka release and is not affiliated with or endorsed by MangaBaka, Oazzies, or the original maintainers.

## Upstream application code

MangaBaka iOS is derived from the open-source [Oazzies/MangaBaka-App](https://github.com/Oazzies/MangaBaka-App), originally maintained by Oazzies and contributors.

The mobile transfer hub adapts the segmented navigation, compact source cards and separate acquisition, review and export steps from the Apache-2.0 upstream implementation. EirenYu uses its own matching, scoped writes and import reconciliation for those steps. [Pinned upstream transfer source](https://github.com/Oazzies/MangaBaka-App/tree/60c5e51c29a7451949f676eaf3aa19f902bc0328/lib/features/library/import)

The upstream application code and this repository's application code are distributed under the [Apache License 2.0](LICENSE), as applicable. Upstream attribution is a permanent part of this project and should not be removed.

## MangaBaka service and data

Data displayed by the client is retrieved from MangaBaka APIs. MangaBaka's data/API licensing and attribution requirements are documented at [mangabaka.org/data/api](https://mangabaka.org/data/api).

The software license for this repository does not grant ownership of or rights to MangaBaka's service/database data. MangaBaka data remains governed by MangaBaka's own data/API terms and policies.

Third-party title metadata, cover artwork, marks, logos, and similar materials remain the property of their respective owners or providers and may be subject to separate licenses, attribution requirements, and usage terms. This project does not claim ownership of MangaBaka branding or third-party cover art.

## Retained application fixture

The retained sample manga title/cover material is used only as an application UI, test, or fixture asset. It is not hosted reading content, and the application does not provide manga chapters or scanlations. Rights in the title, cover artwork, and associated marks remain with their respective owners or providers.

## Fonts

Bundled font and icon license notices are stored in [`assets/fonts/licenses/`](assets/fonts/licenses/):

- Bakbak One — `BakbakOne-OFL-1.1.txt`
- Outfit — `Outfit-OFL-1.1.txt`
- Phosphor Icons — `Phosphor-MIT.txt`

## Dependencies

Flutter, Dart, and third-party packages used by the application remain under their respective licenses. MangaBaka iOS exposes framework and package license information through its in-app **Open-Source Licenses** screen.

## Branding

The Forum illustration at `assets/branding/eirenyu/runtime/forum_eren.webp` is the owner-supplied RGBA WebP from December 12, 2026. The app bundles the original bytes.

“MangaBaka,” MangaBaka branding, the upstream application's branding, and other third-party marks belong to their respective owners. Retaining the existing application logo/icon does not assert ownership, authorization, sponsorship, or endorsement.

The Browse navigation glyph is the MIT-licensed Neuicons Browse SVG by Royyan Wijaya. See [Neuicons](https://github.com/neuicons/neu) and its [license notice](assets/icons/neuicons-LICENSE.txt).

## Library transfer service marks

The service marks identify the platform associated with a transfer option. The respective owners retain their trademarks.

| Service | Source and basis | Bundled treatment |
| --- | --- | --- |
| MyAnimeList | [Simple Icons wordmark](https://github.com/simple-icons/simple-icons/blob/develop/icons/myanimelist.svg), blob `6e87b51397ca9933294ddb21339055ff09200aa2`. [Commons' identification of the original text mark as PD-textlogo](https://commons.wikimedia.org/wiki/File:MyAnimeList_favicon.svg). [Brand blue](https://misterlogo.net/brand/myanimelist/). | Original wordmark contours with fixed `#2E51A2` fill. Rasterized to transparent 192 px PNG. |
| AniList | [Official developer-documentation PNG](https://github.com/AniList/docs/blob/master/docs/public/anilist.png), blob `e503724aa88ac47511b8607b4a07e74838b6676f`. [Commons' PD-textlogo assessment of the same AniList AL mark](https://commons.wikimedia.org/wiki/File:AniList_logo.svg). | Unmodified PNG. |
| Mihon and forks | [Official Mihon SVG](https://github.com/mihonapp/mihon/blob/main/.idea/icon.svg), blob `94682f3d0b1637a0ec7f9dfa5d4d9368cb17efbb), from the [Apache-2.0 project](https://github.com/mihonapp/mihon/blob/main/LICENSE). [Commons identifies the Mihon text mark as PD-textlogo](https://commons.wikimedia.org/wiki/File:Mihon_logo.svg). | Unmodified geometry and colors rasterized to transparent 192 px PNG. |
| MangaBaka | The [official site](https://mangabaka.org/) identifies its [logo PNG](https://mangabaka.org/images/logo.png), which matches its website favicon. | Displays the service-hosted original in the transfer hub and beside the catalogue rating. |
| MangaUpdates | The [official site icon](https://www.mangaupdates.com/images/manga-updates.svg) returned HTTP 429. The pinned [Oazzies app artwork](https://github.com/Oazzies/MangaBaka-App/blob/60c5e51c29a7451949f676eaf3aa19f902bc0328/assets/import/mangaupdates.png) supplies its authentic orange M mark, blob `88c463c6d9ffdab6084be555929cf4d06012f38f`. | Displays the pinned upstream-hosted PNG; list icon when unavailable. |
| ComicK | The [official export page](https://comick.dev/export) declares the [ComicK PNG](https://comick.dev/static/icons/unicorn-256_maskable.png) as its icon. | Displays the official hosted PNG; CSV icon when unavailable. |
| Kitsu | [Kitsu's own iOS favicon](https://github.com/hummingbird-me/kitsu-web/blob/2791b69cccfef97070697f6252b5d6e6f12864b0/src/assets/favicon-ios.png), blob `dc72894fee07785b81daadff4da1d344b8f4650d`. | Displays the original hosted PNG; conversion icon when unavailable. |
| Anime-Planet | The [official homepage](https://www.anime-planet.com/) declares an [Apple touch icon](https://www.anime-planet.com/apple-touch-icon.png?v=WGowMEAKpM). Direct icon requests returned HTTP 403. Redistribution permission for the artwork was not established. | Functional conversion icon. |
