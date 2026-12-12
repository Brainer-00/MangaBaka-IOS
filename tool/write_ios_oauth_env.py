"""Validate the EirenYu OAuth configuration and write the bundled public values."""

import os
import plistlib
import re
from pathlib import Path


def main():
    root = Path(__file__).resolve().parent.parent
    scheme = "io.github.brainer00.eirenyu"
    redirect = f"{scheme}://oauthredirect"
    constants = (root / "lib/core/constants/app_constants.dart").read_text(encoding="utf-8")
    registrations = re.findall(
        r"static\s+const\s+String\s+oauthClientId\s*=\s*'([A-Za-z0-9_-]+)'\s*;",
        constants,
    )
    if len(registrations) != 1:
        raise SystemExit("AppConstants must declare one public OAuth client ID.")
    expected_client_id = registrations[0]
    if os.environ.get("EIRENYU_APP_CLIENT_ID") != expected_client_id:
        raise SystemExit("Configure EIRENYU_APP_CLIENT_ID for the EirenYu registration.")
    if os.environ.get("EIRENYU_APP_REDIRECT_URI") != redirect:
        raise SystemExit("Configure EIRENYU_APP_REDIRECT_URI for the EirenYu registration.")

    with (root / "ios/Runner/Info.plist").open("rb") as source:
        plist = plistlib.load(source)
    schemes = [
        value
        for entry in plist["CFBundleURLTypes"]
        for value in entry["CFBundleURLSchemes"]
    ]
    if schemes != [scheme]:
        raise SystemExit("Info.plist must register the EirenYu OAuth scheme.")

    pattern = r"""static\s+const\s+String\s+oauthRedirectUri\s*=\s*(["'])([^"'\r\n]*)\1\s*;"""
    if [value for _, value in re.findall(pattern, constants)] != [redirect]:
        raise SystemExit("AppConstants does not declare the EirenYu OAuth redirect.")

    (root / ".env").write_text(
        f"EIRENYU_APP_CLIENT_ID={expected_client_id}\n"
        f"EIRENYU_APP_REDIRECT_URI={redirect}\n",
        encoding="utf-8",
    )


if __name__ == "__main__":
    main()
