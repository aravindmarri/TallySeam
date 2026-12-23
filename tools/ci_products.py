#!/usr/bin/env python3
"""The five signed parts of TallySeam, and the signing checks that need no Mac.

One table says, for every part: its target in project.yml, where it is inside TallySeam.app, its
bundle ID, its platform, the GitHub secret that holds its provisioning profile, and the build
setting that receives the profile's name. The release scripts read it from here, so a part can't be
signed but not checked. tools/tests/test_ci_products.py compares it with project.yml and Entitlements/.

Usage (from the repository root; EXPECTED_BUNDLE_ID is the main app's bundle ID):
  ci_products.py table                          one part per line, separated by tabs
  ci_products.py missing                        names of the required secrets that are not set
  ci_products.py profile PART PLIST             checks a decoded provisioning profile; prints UUID, name, expiry
  ci_products.py entitlements PART PLIST        checks the entitlements of a signed part
  ci_products.py export-options PLIST           writes the export options for App Store Connect
Problems are printed as GitHub Actions annotations. Values of secrets are never printed.
Standard library only; works on Windows, Linux and macOS.
"""

from __future__ import annotations

import datetime
import hashlib
import os
import plistlib
import re
import sys
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
GUIDE = "docs/APPLE_SETUP_REQUIRED.md"
GROUPS_KEY = "com.apple.security.application-groups"
WARN_DAYS = 30


@dataclass(frozen=True)
class Product:
    key: str
    target: str
    path: str        # inside TallySeam.app; "." is the app itself
    suffix: str      # added to the main app's bundle ID
    platform: str    # "ios" or "watchos"
    secret: str      # the GitHub environment secret with the base64 provisioning profile
    setting: str     # the build setting that takes the profile's name (project.yml)

    def bundle_id(self, base: str) -> str:
        return base + self.suffix

    def app_groups(self, root: Path = ROOT) -> list[str]:
        """The App Groups the part is signed with, from its entitlements file."""
        with (root / "Entitlements" / f"{self.target}.entitlements").open("rb") as f:
            return sorted(plistlib.load(f).get(GROUPS_KEY, []))


PRODUCTS = (
    Product("app", "TallySeam", ".", "", "ios",
            "APPSTORE_PROFILE_BASE64", "TALLYSEAM_PROFILE_APP"),
    Product("widgets", "TallySeamWidgets", "PlugIns/TallySeamWidgets.appex", ".widgets", "ios",
            "APPSTORE_PROFILE_WIDGETS_BASE64", "TALLYSEAM_PROFILE_WIDGETS"),
    Product("share", "TallySeamShare", "PlugIns/TallySeamShare.appex", ".share", "ios",
            "APPSTORE_PROFILE_SHARE_BASE64", "TALLYSEAM_PROFILE_SHARE"),
    Product("watch", "TallySeamWatch", "Watch/TallySeamWatch.app", ".watchkitapp", "watchos",
            "APPSTORE_PROFILE_WATCH_BASE64", "TALLYSEAM_PROFILE_WATCH"),
    Product("watch-widgets", "TallySeamWatchWidgets",
            "Watch/TallySeamWatch.app/PlugIns/TallySeamWatchWidgets.appex", ".watchkitapp.widgets", "watchos",
            "APPSTORE_PROFILE_WATCH_WIDGETS_BASE64", "TALLYSEAM_PROFILE_WATCH_WIDGETS"),
)
OTHER_SECRETS = ("APPLE_DIST_P12_BASE64", "APPLE_DIST_P12_PASSWORD",
                 "ASC_API_KEY_P8_BASE64", "ASC_API_KEY_ID", "ASC_API_ISSUER_ID")
VARIABLES = ("APPLE_TEAM_ID", "ASC_APP_APPLE_ID")


def product(key: str) -> Product:
    for item in PRODUCTS:
        if item.key == key:
            return item
    raise SystemExit(f"Unknown part '{key}'; expected one of {', '.join(p.key for p in PRODUCTS)}")


def missing(environment: dict[str, str]) -> list[str]:
    names = [p.secret for p in PRODUCTS] + list(OTHER_SECRETS) + list(VARIABLES)
    return [name for name in names if not environment.get(name, "").strip()]


# ---------------------------------------------------------------------------
# Provisioning profile, before the archive
# ---------------------------------------------------------------------------

def check_profile(profile: dict, part: Product, team: str, base: str, groups: list[str],
                  certificate_sha1: str = "", now: datetime.datetime | None = None) -> tuple[list[str], list[str]]:
    """Problems and warnings for one decoded provisioning profile."""
    problems: list[str] = []
    warnings: list[str] = []
    now = now or datetime.datetime.now(datetime.timezone.utc)
    entitlements = profile.get("Entitlements", {})
    bundle_id = part.bundle_id(base)

    if not re.fullmatch(r"[0-9A-Fa-f-]{36}", str(profile.get("UUID", ""))):
        problems.append("the profile has no valid UUID")
    # The name goes into build settings and GITHUB_ENV, so allow only plain characters.
    if not re.fullmatch(r"[A-Za-z0-9 ._-]+", str(profile.get("Name", ""))):
        problems.append("use a profile name with only letters, digits, spaces, dots, hyphens and underscores")
    teams = profile.get("TeamIdentifier") or ["none"]
    if teams[0] != team:
        problems.append(f"the profile belongs to team {teams[0]}, not {team}")
    identifier = entitlements.get("application-identifier", "none")
    if identifier != f"{team}.{bundle_id}":
        problems.append(f"the profile is for '{identifier}', expected '{team}.{bundle_id}'")
    # An App Store profile lists no devices and is not for debugging.
    if "ProvisionedDevices" in profile or "ProvisionsAllDevices" in profile:
        problems.append("the profile lists devices; use an 'App Store Connect' distribution profile")
    if entitlements.get("get-task-allow", False) is not False:
        problems.append("the profile allows debugging (get-task-allow); use a distribution profile")

    allowed = entitlements.get(GROUPS_KEY, [])
    absent = [g for g in groups if g not in allowed]
    if absent:
        problems.append(f"the profile does not contain the App Group {' and '.join(absent)}; assign it to the App ID, "
                        "then edit the profile, generate it again and update the secret")
    extra = [g for g in allowed if g not in groups]
    if extra:
        warnings.append(f"the App ID also has the App Group {' and '.join(extra)}, which this part does not use")

    certificates = [hashlib.sha1(bytes(c)).hexdigest().upper() for c in profile.get("DeveloperCertificates", [])]
    if certificate_sha1 and certificate_sha1.upper() not in certificates:
        problems.append("the profile was made for another certificate than the one in APPLE_DIST_P12_BASE64; edit it, "
                        "select that Apple Distribution certificate and generate it again")

    expiry = profile.get("ExpirationDate")
    if not isinstance(expiry, datetime.datetime):
        problems.append("the profile has no expiry date")
    else:
        if expiry.tzinfo is None:
            expiry = expiry.replace(tzinfo=datetime.timezone.utc)
        days = (expiry - now).days
        if expiry <= now:
            problems.append(f"the profile expired on {expiry:%Y-%m-%d}; renew it")
        elif days < WARN_DAYS:
            warnings.append(f"the profile expires on {expiry:%Y-%m-%d} ({days} days); renew it")
    return problems, warnings


# ---------------------------------------------------------------------------
# Signed parts, after the archive
# ---------------------------------------------------------------------------

def check_entitlements(signed: dict, part: Product, team: str, base: str, groups: list[str]) -> list[str]:
    """Problems with the entitlements a part was really signed with."""
    problems: list[str] = []
    expected = f"{team}.{part.bundle_id(base)}"
    if signed.get("application-identifier") != expected:
        problems.append(f"application-identifier is '{signed.get('application-identifier')}', expected '{expected}'")
    if signed.get("com.apple.developer.team-identifier") != team:
        problems.append(f"team-identifier is '{signed.get('com.apple.developer.team-identifier')}', expected '{team}'")
    if sorted(signed.get(GROUPS_KEY, [])) != sorted(groups):
        problems.append(f"App Groups are {sorted(signed.get(GROUPS_KEY, []))}, expected exactly {sorted(groups)}")
    if signed.get("get-task-allow", False) is not False:
        problems.append("get-task-allow is set (a debug signature)")
    # Anything else that comes from a capability was not asked for in Entitlements/.
    known = {"com.apple.developer.team-identifier", GROUPS_KEY}
    unexpected = sorted(k for k in signed
                        if k.startswith(("com.apple.developer.", "com.apple.security.")) and k not in known)
    if unexpected:
        problems.append(f"unexpected entitlements: {', '.join(unexpected)}")
    return problems


def export_options(team: str, base: str, names: dict[str, str]) -> dict:
    return {
        "method": "app-store-connect",
        "destination": "upload",
        "signingStyle": "manual",
        "teamID": team,
        "signingCertificate": "Apple Distribution",
        "provisioningProfiles": {p.bundle_id(base): names[p.setting] for p in PRODUCTS},
        "uploadSymbols": True,
        "manageAppVersionAndBuildNumber": False,
        "testFlightInternalTestingOnly": False,
    }


# ---------------------------------------------------------------------------
# Command line
# ---------------------------------------------------------------------------

def need(name: str) -> str:
    value = os.environ.get(name, "")
    if not value:
        raise SystemExit(f"::error title=Signing setup::{name} is not set. See {GUIDE}.")
    return value


def load(path: str) -> dict:
    with open(path, "rb") as f:
        value = plistlib.load(f)
    if not isinstance(value, dict):
        raise ValueError("not a dictionary")
    return value


def main(argv: list[str]) -> int:
    command = argv[1] if len(argv) > 1 else ""
    if command == "table" and len(argv) == 2:
        base = need("EXPECTED_BUNDLE_ID")
        for p in PRODUCTS:
            print("\t".join((p.key, p.target, p.path, p.bundle_id(base), p.platform, p.secret, p.setting)))
        return 0
    if command == "missing" and len(argv) == 2:
        print(" ".join(missing(dict(os.environ))))
        return 0
    if command in ("profile", "entitlements") and len(argv) == 4:
        part, base, team = product(argv[2]), need("EXPECTED_BUNDLE_ID"), need("APPLE_TEAM_ID")
        title = "Provisioning profile" if command == "profile" else "Signature"
        name = part.secret if command == "profile" else part.target
        try:
            value = load(argv[3])
        except Exception:  # plistlib raises several types for bad input
            print(f"::error title={title}::{name}: could not be read as a property list. See {GUIDE}.", file=sys.stderr)
            return 1
        warnings: list[str] = []
        if command == "profile":
            problems, warnings = check_profile(value, part, team, base, part.app_groups(),
                                               os.environ.get("SIGNING_CERT_SHA1", ""))
        else:
            problems = check_entitlements(value, part, team, base, part.app_groups())
        for text in warnings:
            print(f"::warning title={title}::{name}: {text}.", file=sys.stderr)
        for text in problems:
            print(f"::error title={title}::{name}: {text}. See {GUIDE}.", file=sys.stderr)
        if problems:
            return 1
        if command == "profile":
            print(f"{value['UUID']}\t{value['Name']}\t{value['ExpirationDate']:%Y-%m-%d}")
        return 0
    if command == "export-options" and len(argv) == 3:
        options = export_options(need("APPLE_TEAM_ID"), need("EXPECTED_BUNDLE_ID"),
                                 {p.setting: need(p.setting) for p in PRODUCTS})
        with open(argv[2], "wb") as f:
            plistlib.dump(options, f)
        return 0
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
