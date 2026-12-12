# Privacy Policy for EirenYu

Last updated: December 12, 2026

This policy explains the behavior of the EirenYu application in this repository.

## Scope

This privacy policy applies to **EirenYu**, the independently maintained app published in this repository.

[MangaBaka](https://mangabaka.org/) is a separate third-party service. MangaBaka processes requests under its own policies.

## MangaBaka account authentication

Sign-in is performed through MangaBaka's OAuth/OpenID authorization experience in the system browser. EirenYu does not ask for a MangaBaka password in a custom form.

EirenYu is a native/public client using Authorization Code with PKCE `S256`. After authorization, OAuth tokens are used to access the authenticated MangaBaka API. The app requests these scopes:

- `openid` to identify the signed-in session through OpenID Connect;
- `profile` to retrieve basic MangaBaka profile information;
- `library.read` to read the user's MangaBaka library;
- `library.write` to update the user's MangaBaka library;
- `stack.read` and `stack.write` to read and manage Stacks; and
- `offline_access` to obtain a refresh token so a session can continue without sign-in on every use.

The implementation is described in [docs/OAUTH.md](docs/OAUTH.md).

## Local storage and iOS reinstall behavior

EirenYu stores data locally so it can maintain a session and provide its features:

- OAuth access, refresh, and ID tokens, token-expiration data, and cached profile state use `flutter_secure_storage`. On iOS, this is Keychain-backed storage.
- MangaBaka library data, including private list data you can access, is cached by verified account in the app’s local SQLite database.
- Application preferences, synchronization metadata, news, title metadata, and other cache information may be stored locally.
- Sanitized diagnostic logs may be stored locally.

EirenYu uses its own app container and Keychain services. When the installation marker is missing, EirenYu clears its retained MangaBaka credentials, cached profile, and AniList import credentials before allowing session restoration. iOS can keep Keychain entries after deleting an app. EirenYu blocks session restoration if cleanup or saving the marker fails, then retries on a later launch.

EirenYu v2 requires a fresh installation and a new MangaBaka sign-in. The previous app’s local data and credentials stay with that app. EirenYu updates and relaunches keep the current installation marker.

Keychain protection does not apply to every local file. The SQLite database, ordinary preferences, caches, synchronization metadata, installation sentinel, and diagnostic log files should not be assumed to have application-level encryption.

## Logout

Explicit logout clears MangaBaka authentication credentials and cached profile state from local secure storage and clears the locally cached MangaBaka library.

Logout does **not** currently claim to revoke OAuth tokens on MangaBaka's servers or perform a guaranteed server-side end-session action. Other application preferences, caches, synchronization metadata, or log files may remain until cleared through the application or operating system, or until the application and its data are removed.

## MangaBaka requests and remote media

Search, browse, profile, library, and identifier-lookup requests are sent to MangaBaka APIs. MangaBaka controls server-side processing of those requests. Review [MangaBaka's privacy policy](https://mangabaka.org/about/privacy) for its practices.

Remote covers, avatars, provider marks, and similar media may be fetched directly from hosts referenced by MangaBaka data. Those hosts can receive ordinary network metadata such as the device's IP address, request headers, and request timing.

## Website icons from Google

For certain external-link displays, EirenYu requests website icons from Google's favicon endpoint at `www.google.com/s2/favicons`. When such an icon is loaded, Google receives ordinary network metadata and the requested favicon domain. Google is an independent third party with its own policies.

## Barcode scanner and camera

Camera permission may be explicitly requested during onboarding or when the user chooses barcode scanning. The camera is used to detect a barcode; EirenYu does not intentionally upload camera images.

After a barcode is decoded, the resulting ISBN or other identifier is sent to MangaBaka's identifier-lookup API so MangaBaka can resolve a book or title.

## Imports

Files selected for import are processed locally by EirenYu. Supported parsing includes plain-text, CSV, JSON, XML export, and backup-style formats. Imported entries that the user chooses to match or save may cause normal MangaBaka API requests required for those actions.

To import a public AniList list, EirenYu sends the username you enter to AniList’s GraphQL API. You can also authorize AniList access in the browser to import an account list. EirenYu checks the connected account with AniList and stores the token in Keychain under the active MangaBaka account. Use Disconnect in the AniList import screen to remove that local connection. [AniList](https://anilist.co/)

Export writes a file that can contain private reading history or other library fields. Files you save or share pass to the destination you select. An exported file remains there until you or the destination delete it.

## GitHub update checks

EirenYu contacts GitHub’s releases API at launch and when you check manually in Settings. GitHub receives request headers and ordinary network metadata such as your IP address. EirenYu renders release notes in the app without loading embedded images. Get IPA and Release History open the canonical GitHub pages in a browser.

## Diagnostic logs

Diagnostic logs are stored locally. Logging sanitization redacts or removes tokens, OAuth values, email addresses, sensitive URL query data, local user-home paths, raw stack traces, and raw error values from logs intended to be shareable.

Logs are not automatically uploaded by EirenYu. Users can explicitly copy or share diagnostic logs. Sanitization reduces risk but is not an infallible guarantee, so users should review a log before posting or sharing it publicly.

## Analytics, advertising, and crash reporting

EirenYu does not currently bundle an advertising SDK, behavioral analytics SDK, or third-party crash-reporting SDK. This statement describes this application's current dependencies and does not make claims about MangaBaka or another third-party service.

## Data sale

This project does not sell personal data.

## Third-party services

Depending on the features and content used, EirenYu may interact with:

- **MangaBaka** for browsing, search, authorization, profile, library, and identifier-lookup requests;
- **media hosts referenced by MangaBaka data** for covers, avatars, and similar content;
- **Google** for favicons shown with certain external links;
- **GitHub** for release and update checks and project links;
- **AniList** when you choose a public or authorized AniList import; and
- **external websites** that the user chooses to open from the application.

Each third-party service has its own terms and privacy practices. Opening an external website leaves EirenYu.

## Deleting local data

Practical options for local data are:

- Use logout to clear local MangaBaka authentication/profile data and the locally cached MangaBaka library.
- Clear diagnostic logs from the Logs screen.
- Remove the application and its app data to clear ordinary local preferences, databases, caches, synchronization metadata, and logs, subject to operating-system behavior. On a later fresh iOS installation, the installation guard clears EirenYu’s retained MangaBaka authentication and AniList import values from Keychain before session restoration.

EirenYu does not currently promise server-side MangaBaka account or data deletion. Use MangaBaka's own account controls and policies for data held by MangaBaka.

## Security

Security reporting instructions are in [SECURITY.md](SECURITY.md). Do not publish tokens, credentials, private logs, or sensitive vulnerability details in a public issue.

## Changes

This policy may evolve as the project changes. Git history records revisions to this document, and material application changes should update it.

## Contact

For ordinary, non-sensitive privacy questions, use the repository's [Issues page](https://github.com/Brainer-00/EirenYu/issues).

For security-sensitive information, **do not open a public issue**. Use the private vulnerability-reporting process described in [SECURITY.md](SECURITY.md).
