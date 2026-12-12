# Release checklist

## EirenYu v2.0.0

- [ ] Verify the release candidate on the feature branch, including the generated version, analyzer, automated tests, and the unsigned IPA checksum.
- [ ] Configure the EirenYu MangaBaka Actions values and the AniList callback. Use [the OAuth guide](OAUTH.md).
- [ ] Sign the IPA and install it as EirenYu on a physical iPhone. If the tool supports coexistence, leave MangaBaka iOS v1 installed for the test.
- [ ] Sign in with an existing MangaBaka account and verify its library before changing data. Check account switching, logout, and independent storage.
- [ ] Verify AniList consent and import, Files and Share, alternate app icons, and the App Update flow using controlled release data.
- [ ] Verify art and provider-mark distribution rights, repository security settings, and any remaining review findings.
- [ ] Merge through the required checks on `develop/v2` and `main`. Verify the published README and the OAuth icon URL from `main` before updating the provider icon.
- [ ] After explicit release authorization, tag the reviewed commit on `main`. Verify the fresh-install notice and the two IPA assets against [the v2.0.0 notes](releases/v2.0.0.md).

See the [MangaBaka iOS v1.0.0 historical release record](RELEASE_HISTORY_V1.md) for the earlier project.
