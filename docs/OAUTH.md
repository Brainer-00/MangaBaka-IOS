# EirenYu OAuth

EirenYu uses MangaBaka's native public registration with Authorization Code and PKCE S256. Sign-in takes place in an iOS authorization session. The public client ID identifies the EirenYu registration. The app uses no client secret.

## Build configuration

Set `EIRENYU_APP_CLIENT_ID` and `EIRENYU_APP_REDIRECT_URI` in the repository's Actions secrets before requesting an IPA. Set the redirect exactly to `io.github.brainer00.eirenyu://oauthredirect`. The iOS build checks the ID, the redirect, and the native scheme before it writes the bundled configuration. For local work, copy `.env.example` to the ignored `.env` and use the matching registration values.

The login session uses the registered redirect, OAuth state, and PKCE. Sign-in and refresh use the same provider configuration. The app asks for `openid`, `profile`, `library.read`, `library.write`, `stack.read`, `stack.write`, and `offline_access`. Features that require an additional permission request it when needed.

## Storage and installation

EirenYu uses its own iOS bundle ID and Keychain services. A dedicated installation preference gates restoration. If it is missing, EirenYu clears its retained MangaBaka sign-in and AniList import credentials before recording the new installation. If cleanup fails, startup blocks session restoration and retries the cleanup on a later launch.

MangaBaka iOS v1 keeps its own OAuth registration, tokens, app container, and data. EirenYu requires a separate sign-in and loads the library for the verified account. Sign-in and installation do not write to the remote library. Normal logout clears the local MangaBaka session. Use the provider's website for server-side account or authorization controls. [Privacy policy](../PRIVACY.md)

## AniList imports

EirenYu supports importing a public manga list by username. The separate account connection uses AniList's implicit authorization flow and the exact registered callback `io.github.brainer00.eirenyu://anilistredirect`. Register that URI for EirenYu in the AniList developer settings before testing authenticated imports. The request uses the registered URI without sending a separate `redirect_uri` parameter.

The app associates the callback with its initiating request, checks expiration, and uses AniList's Viewer API to verify the account. The token is stored in Keychain for the current MangaBaka owner and used to retrieve the AniList list the user asks to import.
