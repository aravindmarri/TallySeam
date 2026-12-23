"""Tests for the five signed parts of TallySeam: tools/ci_products.py against project.yml and Entitlements/,
and the release scripts themselves with stand-ins for Apple's tools, so they can be tested without a Mac.
Every certificate, profile, team and name here is made up. Run from the repository root:
python3 -m unittest discover -s tools/tests -v
"""

import base64
import datetime
import hashlib
import os
import plistlib
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))

import check_app_store  # noqa: E402
import ci_products as cp  # noqa: E402

BASE = "io.github.aravindmarri.tallyseam"
TEAM = "ABCDE12345"
CERTIFICATE = b"a made-up certificate"
SHA1 = hashlib.sha1(CERTIFICATE).hexdigest().upper()
NOW = datetime.datetime(2026, 12, 23, tzinfo=datetime.timezone.utc)
SCRIPTS = shutil.which("bash") is not None and os.name == "posix"


def targets() -> dict:
    """The targets of project.yml, as text (the standard library has no YAML reader)."""
    text = (ROOT / "project.yml").read_text(encoding="utf-8")
    body = text[text.index("\ntargets:\n"):text.index("\nschemes:\n")]
    parts = re.split(r"^  (\w+):\n", body, flags=re.M)[1:]
    return dict(zip(parts[::2], parts[1::2]))


def setting(target: str, name: str) -> str:
    match = re.search(rf"^        {name}: (.*)$", targets()[target], re.M)
    return match.group(1).strip('"') if match else ""


def profile(part: cp.Product, **changes) -> dict:
    """A profile as Apple makes it for an App Store build, reduced to what matters here."""
    number = [p.key for p in cp.PRODUCTS].index(part.key) + 1
    value = {
        "UUID": f"{number:08d}-0000-4000-8000-000000000000",
        "Name": f"TallySeam {part.key} App Store",
        "TeamIdentifier": [TEAM],
        "ExpirationDate": datetime.datetime(2099, 1, 1),
        "DeveloperCertificates": [CERTIFICATE],
        "Entitlements": {
            "application-identifier": f"{TEAM}.{part.bundle_id(BASE)}",
            "com.apple.developer.team-identifier": TEAM,
            "get-task-allow": False,
            "beta-reports-active": True,
            cp.GROUPS_KEY: part.app_groups(),
        },
    }
    for key, change in changes.items():
        if key in ("identifier", "groups", "debug"):
            name = {"identifier": "application-identifier", "groups": cp.GROUPS_KEY, "debug": "get-task-allow"}[key]
            value["Entitlements"][name] = change
        else:
            value[key] = change
    return value


class TableTests(unittest.TestCase):
    def test_table_matches_the_project(self):
        embedded = {name for name, body in targets().items() if "PROVISIONING_PROFILE_SPECIFIER" in body}
        self.assertEqual({p.target for p in cp.PRODUCTS}, embedded)
        for p in cp.PRODUCTS:
            self.assertEqual(setting(p.target, "PRODUCT_BUNDLE_IDENTIFIER"), p.bundle_id(BASE))
            self.assertEqual(setting(p.target, "PROVISIONING_PROFILE_SPECIFIER"), f"$({p.setting})")
            self.assertEqual(setting(p.target, "CODE_SIGN_ENTITLEMENTS"), f"Entitlements/{p.target}.entitlements")
            platform = re.search(r"^    platform: (\w+)$", targets()[p.target], re.M).group(1)
            self.assertEqual(platform.lower(), p.platform)
            # Without SKIP_INSTALL an embedded part is also installed on its own, and the archive is no app archive.
            self.assertEqual(setting(p.target, "SKIP_INSTALL"), "" if p.key == "app" else "YES")

    def test_watch_app_says_it_is_a_watch_app(self):
        # Xcode has no INFOPLIST_KEY_ setting for WKApplication, so the key has to be in the file.
        name = setting("TallySeamWatch", "INFOPLIST_FILE")
        self.assertEqual(name, "TallySeamWatch/Info.plist")
        self.assertIs(plistlib.loads((ROOT / name).read_bytes()).get("WKApplication"), True)
        self.assertNotIn("INFOPLIST_KEY_WKApplication:", targets()["TallySeamWatch"])
        self.assertEqual(setting("TallySeamWatch", "INFOPLIST_KEY_WKCompanionAppBundleIdentifier"), BASE)

    def test_privacy_parts_match_the_project(self):
        self.assertEqual(set(check_app_store.PARTS), {p.target for p in cp.PRODUCTS})
        for target, (_, folders) in check_app_store.PARTS.items():
            sources = set(re.findall(r"^      - path: (\w+)$", targets()[target], re.M))
            # The app may be checked for a shared folder before it compiles it, never the other way round.
            self.assertEqual(sources - set(folders), set(), target)
            if target != "TallySeam":
                self.assertEqual(sources, set(folders), target)

    def test_widgets_and_watch_can_not_read_shared_files(self):
        groups = {p.key: p.app_groups() for p in cp.PRODUCTS}
        self.assertEqual(groups["app"], [f"group.{BASE}", f"group.{BASE}.share"])
        self.assertEqual(groups["share"], [f"group.{BASE}.share"])
        for key in ("widgets", "watch", "watch-widgets"):
            self.assertEqual(groups[key], [f"group.{BASE}"])

    def test_release_workflow_passes_every_secret_and_setting(self):
        text = (ROOT / ".github/workflows/testflight.yml").read_text(encoding="utf-8")
        for p in cp.PRODUCTS:
            line = f"{p.secret}: ${{{{ secrets.{p.secret} }}}}"
            self.assertEqual(text.count(line), 2, f"{line}: once to check that it is set, once to install it")
            self.assertIn(f'{p.setting}="${p.setting}"', text)
        self.assertNotIn("PROVISIONING_PROFILE_SPECIFIER=", text, "it would be used for every target")

    def test_guide_names_every_identifier_and_secret(self):
        guide = (ROOT / cp.GUIDE).read_text(encoding="utf-8")
        for p in cp.PRODUCTS:
            for text in [p.bundle_id(BASE), p.secret] + p.app_groups():
                self.assertIn(f"`{text}`", guide)

    def test_missing_names_what_is_not_set(self):
        everything = {name: "x" for name in [p.secret for p in cp.PRODUCTS] + list(cp.OTHER_SECRETS) + list(cp.VARIABLES)}
        self.assertEqual(cp.missing(everything), [])
        everything["APPSTORE_PROFILE_WATCH_BASE64"] = " \n"
        del everything["ASC_API_KEY_ID"]
        self.assertEqual(cp.missing(everything), ["APPSTORE_PROFILE_WATCH_BASE64", "ASC_API_KEY_ID"])


class ProfileTests(unittest.TestCase):
    def check(self, key="widgets", sha1=SHA1, **changes):
        part = cp.product(key)
        return cp.check_profile(profile(part, **changes), part, TEAM, BASE, part.app_groups(), sha1, NOW)

    def assertProblem(self, text, **changes):
        problems, _ = self.check(**changes)
        self.assertTrue(any(text in p for p in problems), f"'{text}' not in {problems}")

    def test_right_profiles_pass(self):
        for p in cp.PRODUCTS:
            self.assertEqual(self.check(p.key), ([], []))

    def test_profile_of_another_part_fails(self):
        self.assertProblem("is for", identifier=f"{TEAM}.{BASE}")
        self.assertProblem("is for", identifier=f"{TEAM}.*")

    def test_other_team_fails(self):
        self.assertProblem("belongs to team", TeamIdentifier=["ZZZZZ99999"])

    def test_development_and_ad_hoc_profiles_fail(self):
        self.assertProblem("lists devices", ProvisionedDevices=["1"])
        self.assertProblem("lists devices", ProvisionsAllDevices=True)
        self.assertProblem("allows debugging", debug=True)

    def test_app_group_must_be_in_the_profile(self):
        self.assertProblem(f"does not contain the App Group group.{BASE};", groups=[])
        self.assertProblem(f"does not contain the App Group group.{BASE}.share;", key="app", groups=[f"group.{BASE}"])

    def test_an_app_group_too_many_is_a_warning(self):
        problems, warnings = self.check("share", groups=[f"group.{BASE}", f"group.{BASE}.share"])
        self.assertEqual(problems, [])
        self.assertIn(f"also has the App Group group.{BASE},", warnings[0])

    def test_other_certificate_fails(self):
        self.assertProblem("another certificate", DeveloperCertificates=[b"other"])
        self.assertEqual(self.check(sha1="", DeveloperCertificates=[b"other"])[0], [])

    def test_expiry(self):
        self.assertProblem("expired on 2026-12-01", ExpirationDate=datetime.datetime(2026, 12, 1))
        problems, warnings = self.check(ExpirationDate=datetime.datetime(2027, 1, 2))
        self.assertEqual(problems, [])
        self.assertIn("(10 days)", warnings[0])

    def test_name_that_could_break_a_build_setting_fails(self):
        self.assertProblem("use a profile name", Name="Tally\nX=1")
        self.assertProblem("use a profile name", Name="$(HOME)")


class EntitlementTests(unittest.TestCase):
    def check(self, key="share", **changes):
        part = cp.product(key)
        signed = dict(profile(part)["Entitlements"], **{k.replace("__", "-"): v for k, v in changes.items()})
        return cp.check_entitlements(signed, part, TEAM, BASE, part.app_groups())

    def test_right_entitlements_pass(self):
        for p in cp.PRODUCTS:
            self.assertEqual(self.check(p.key), [])

    def test_app_groups_must_be_exact(self):
        part = cp.product("share")
        for groups in ([], [f"group.{BASE}"], [f"group.{BASE}", f"group.{BASE}.share"]):
            signed = dict(profile(part)["Entitlements"], **{cp.GROUPS_KEY: groups})
            self.assertIn("App Groups are", cp.check_entitlements(signed, part, TEAM, BASE, part.app_groups())[0])

    def test_debug_signature_and_unexpected_capability_fail(self):
        self.assertIn("get-task-allow", self.check(**{"get-task-allow": True})[0])
        self.assertIn("com.apple.developer.icloud-services", self.check(**{"com.apple.developer.icloud-services": ["CloudKit"]})[0])

    def test_export_options_name_five_profiles(self):
        names = {p.setting: p.key for p in cp.PRODUCTS}
        options = cp.export_options(TEAM, BASE, names)
        self.assertEqual(options["provisioningProfiles"], {
            BASE: "app", BASE + ".widgets": "widgets", BASE + ".share": "share",
            BASE + ".watchkitapp": "watch", BASE + ".watchkitapp.widgets": "watch-widgets"})
        self.assertEqual(options["method"], "app-store-connect")


# Stand-ins for Apple's tools. A "program" in the made-up app is a text file with lines such as "archs=arm64".
SECURITY = """#!/bin/bash
echo "security $1" >> "$CALLS"
case "$1" in
  list-keychains) [ "${4:-}" = "-s" ] || echo '    "/Users/x/login.keychain-db"' ;;
  find-identity) echo '  1) SHA1HERE "Apple Distribution: Example Owner (TEAMHERE)"'; echo '     1 valid identities found' ;;
  cms) cp "$4" "$6"; grep -q "<plist" "$4" ;;
  create-keychain) touch "$4" ;;
  delete-keychain) rm -f "$2" ;;
esac
"""
PLUTIL = """#!PYTHON -IS
import plistlib, sys
args = sys.argv[1:]
try:
    with open(args[-1], "rb") as f:
        value = plistlib.load(f)
except Exception:
    print("not a plist"); sys.exit(1)
if args[0] == "-extract":
    for key in args[1].split("."):
        try:
            value = value[int(key)] if isinstance(value, list) else value[key]
        except (KeyError, IndexError, ValueError, TypeError):
            print("Could not extract value"); sys.exit(1)
    if args[2] == "raw":
        print({True: "true", False: "false"}[value] if isinstance(value, bool) else
              len(value) if isinstance(value, list) else "\\n".join(value) if isinstance(value, dict) else value)
    else:
        print(plistlib.dumps(value if isinstance(value, (dict, list)) else [value]).decode())
"""
STAND_INS = {
    "security": SECURITY.replace("SHA1HERE", SHA1).replace("TEAMHERE", TEAM),
    "plutil": PLUTIL.replace("PYTHON", sys.executable),
    "lipo": '#!/bin/bash\nsed -n "s/^archs=//p" "$2"\n',
    "vtool": '#!/bin/bash\nsed -n "s/^platform=/ platform /p" "$2"\n',
    "otool": '#!/bin/bash\necho "$2:"\nsed -n "s/^link=\\(.*\\)/\\t\\1 (compatibility version 1.0.0)/p" "$2"\n',
    "xcrun": '#!/bin/bash\n[ "$1" = assetutil ] && cat "$3"\n',
    "strings": '#!/bin/bash\ncat "$2"\n',
    "codesign": """#!/bin/bash
for LAST; do :; done
case "$*" in
  --verify*) [ ! -e "$LAST/broken" ] ;;
  *--entitlements*) cat "$LAST/signed.plist" ;;
  *) printf 'Authority=%s\\nTeamIdentifier=%s\\n' "$(cat "$LAST/authority")" "$(cat "$LAST/team")" >&2 ;;
esac
""",
}


@unittest.skipUnless(SCRIPTS, "needs bash")
class ScriptTestCase(unittest.TestCase):
    def setUp(self):
        self.folder = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.folder, True)
        tools = self.folder / "bin"
        tools.mkdir()
        for name, text in STAND_INS.items():
            path = tools / name
            path.write_text(text, encoding="utf-8")
            path.chmod(path.stat().st_mode | stat.S_IXUSR)
        for name in ("home", "runner"):
            (self.folder / name).mkdir()
        (self.folder / "env").touch()
        self.env = {
            "PATH": f"{tools}{os.pathsep}{Path(sys.executable).parent}{os.pathsep}{os.environ['PATH']}",
            "HOME": str(self.folder / "home"), "RUNNER_TEMP": str(self.folder / "runner"),
            "GITHUB_ENV": str(self.folder / "env"), "GITHUB_STEP_SUMMARY": str(self.folder / "summary.md"),
            "CALLS": str(self.folder / "calls"), "EXPECTED_BUNDLE_ID": BASE, "APPLE_TEAM_ID": TEAM,
        }

    def script(self, name, *arguments):
        done = subprocess.run(["bash", str(ROOT / "tools" / name), *map(str, arguments)], env=self.env,
                              capture_output=True, text=True, check=False)
        return done.returncode, done.stdout + done.stderr


class SigningSetupTests(ScriptTestCase):
    PASSWORD = "made-up-password"

    def setUp(self):
        super().setUp()
        self.env["APPLE_DIST_P12_BASE64"] = base64.b64encode(b"made-up p12").decode()
        self.env["APPLE_DIST_P12_PASSWORD"] = self.PASSWORD
        for p in cp.PRODUCTS:
            self.set_profile(p.key)

    def set_profile(self, key, **changes):
        part = cp.product(key)
        self.env[part.secret] = base64.b64encode(plistlib.dumps(profile(part, **changes))).decode()

    def installed(self):
        return sorted(p.name for p in (self.folder / "home").rglob("*.mobileprovision"))

    def test_installs_five_profiles_and_cleans_up(self):
        code, out = self.script("ci_signing_setup.sh")
        self.assertEqual(code, 0, out)
        self.assertEqual(len(self.installed()), 10, "five profiles in both folders Xcode reads")
        values = dict(line.split("=", 1) for line in (self.folder / "env").read_text().splitlines())
        for p in cp.PRODUCTS:
            self.assertEqual(values[p.setting], f"TallySeam {p.key} App Store")
        self.assertEqual(len(values["PROFILE_UUIDS"].split()), 5)
        self.assertNotIn(self.PASSWORD, out)
        for p in cp.PRODUCTS:
            self.assertNotIn(self.env[p.secret], out)
        (self.folder / "runner" / "release").mkdir()
        self.assertEqual(self.script("ci_signing_cleanup.sh")[0], 0)
        self.assertEqual(self.installed(), [])
        self.assertEqual(list((self.folder / "runner").iterdir()), [])

    def test_cleanup_finds_the_profiles_without_the_list(self):
        self.assertEqual(self.script("ci_signing_setup.sh")[0], 0)
        values = dict(line.split("=", 1) for line in (self.folder / "env").read_text().splitlines())
        (self.folder / "runner/signing/installed-profiles.txt").unlink()
        self.env["PROFILE_UUIDS"] = values["PROFILE_UUIDS"]
        self.assertEqual(self.script("ci_signing_cleanup.sh")[0], 0)
        self.assertEqual(self.installed(), [])

    def test_a_missing_secret_is_named(self):
        del self.env["APPSTORE_PROFILE_SHARE_BASE64"]
        code, out = self.script("ci_signing_setup.sh")
        self.assertEqual(code, 1)
        self.assertIn("APPSTORE_PROFILE_SHARE_BASE64 is not set. See docs/APPLE_SETUP_REQUIRED.md", out)

    def test_every_wrong_profile_is_named_and_none_is_installed(self):
        self.set_profile("app", groups=[f"group.{BASE}"])
        self.set_profile("watch", ExpirationDate=datetime.datetime(2020, 1, 1))
        self.env["APPSTORE_PROFILE_WIDGETS_BASE64"] = base64.b64encode(b"not a profile").decode()
        code, out = self.script("ci_signing_setup.sh")
        self.assertEqual(code, 1)
        self.assertIn(f"APPSTORE_PROFILE_BASE64: the profile does not contain the App Group group.{BASE}.share", out)
        self.assertIn("APPSTORE_PROFILE_WATCH_BASE64: the profile expired on 2020-01-01", out)
        self.assertIn("APPSTORE_PROFILE_WIDGETS_BASE64 is not a provisioning profile", out)
        self.assertEqual(self.installed(), [])

    def test_two_profiles_with_one_name_fail(self):
        self.set_profile("app", Name="TallySeam")
        self.set_profile("widgets", Name="TallySeam")
        code, out = self.script("ci_signing_setup.sh")
        self.assertEqual(code, 1)
        self.assertIn("have the same name ('TallySeam')", out)


class AppVerificationTests(ScriptTestCase):
    """A made-up TallySeam.app with everything a release has, then one thing wrong at a time."""

    def setUp(self):
        super().setUp()
        self.app = self.folder / "TallySeam.app"
        for p in cp.PRODUCTS:
            watch = p.platform == "watchos"
            info = {
                "CFBundleIdentifier": p.bundle_id(BASE), "CFBundleShortVersionString": "2.3", "CFBundleVersion": "10001.1",
                "DTPlatformName": "watchos" if watch else "iphoneos", "MinimumOSVersion": "10.0" if watch else "17.0",
                "CFBundleSupportedPlatforms": ["WatchOS" if watch else "iPhoneOS"], "CFBundleDisplayName": "TallySeam",
            }
            if p.key == "app":
                info |= {
                    "CFBundleIcons": {"CFBundlePrimaryIcon": {"CFBundleIconName": "AppIcon"}},
                    "NSCameraUsageDescription": "x", "NSPhotoLibraryAddUsageDescription": "x", "NSFaceIDUsageDescription": "x",
                    "NSMicrophoneUsageDescription": "x", "NSSpeechRecognitionUsageDescription": "x",
                    "UILaunchScreen": {"UIColorName": "LaunchBackground"}, "UIApplicationSceneManifest": {"a": 1},
                    "ITSAppUsesNonExemptEncryption": False, "UIRequiredDeviceCapabilities": ["arm64"],
                }
            elif p.key == "watch":
                info |= {"WKApplication": True, "WKCompanionAppBundleIdentifier": BASE}
            elif p.key == "share":
                info["NSExtension"] = {"NSExtensionPointIdentifier": "com.apple.share-services", "NSExtensionAttributes": {
                    "NSExtensionActivationRule": {"NSExtensionActivationSupportsImageWithMaxCount": 1}}}
            else:
                info["NSExtension"] = {"NSExtensionPointIdentifier": "com.apple.widgetkit-extension"}
            folder = self.part(p.key)
            folder.mkdir(parents=True, exist_ok=True)
            self.info(p.key, info)
            self.program(p.key, archs="arm64_32 arm64" if watch else "arm64", platform="WATCHOS" if watch else "IOS")
            shutil.copy(ROOT / "TallySeamWidgets/PrivacyInfo.xcprivacy", folder / "PrivacyInfo.xcprivacy")
            (folder / "embedded.mobileprovision").touch()
            (folder / "authority").write_text("Apple Distribution: Example Owner (ABCDE12345)")
            (folder / "team").write_text(TEAM)
            (folder / "signed.plist").write_bytes(plistlib.dumps(profile(p)["Entitlements"]))
        for key in ("app", "watch"):
            (self.part(key) / "Assets.car").write_text('"Name" : "AppIcon"\n"Name" : "LaunchBackground"\n')

    def part(self, key):
        return self.app / cp.product(key).path

    def info(self, key, changes):
        path = self.part(key) / "Info.plist"
        value = plistlib.loads(path.read_bytes()) if path.exists() else {}
        value |= changes
        path.write_bytes(plistlib.dumps(value))

    def program(self, key, archs="arm64", platform="IOS", link="/usr/lib/libSystem.B.dylib", text=""):
        (self.part(key) / cp.product(key).target).write_text(f"archs={archs}\nplatform={platform}\nlink={link}\n{text}\n")

    def assertRefused(self, *texts, script="ci_verify_app.sh"):
        """One run names every problem, so a test can break several things at once."""
        code, out = self.script(script, self.app)
        self.assertEqual(code, 1, out)
        for text in texts:
            self.assertIn(text, out)

    def test_complete_app_passes(self):
        code, out = self.script("ci_verify_app.sh", self.app)
        self.assertEqual(code, 0, out)
        summary = (self.folder / "summary.md").read_text()
        for p in cp.PRODUCTS:
            self.assertIn(f"| {p.target} | `{p.bundle_id(BASE)}` | 2.3 (10001.1) |", summary)
        code, out = self.script("ci_verify_signature.sh", self.app)
        self.assertEqual(code, 0, out)

    def test_every_part_must_be_there(self):
        for key in ("widgets", "share", "watch-widgets"):
            shutil.rmtree(self.part(key))
        self.assertRefused("TallySeamWidgets is not in the app", "TallySeamShare is not in the app",
                           "TallySeamWatchWidgets is not in the app", "Embedded parts are: Watch/TallySeamWatch.app; expected:")
        shutil.rmtree(self.app / "Watch")
        self.assertRefused("TallySeamWatch is not in the app")

    def test_nothing_else_may_be_embedded(self):
        (self.app / "PlugIns/Other.appex").mkdir()
        self.assertRefused("Embedded parts are: PlugIns/Other.appex")

    def test_identity_of_each_part(self):
        self.info("watch-widgets", {"CFBundleVersion": "1"})
        self.info("share", {"CFBundleIdentifier": BASE + ".sharing"})
        self.info("watch", {"DTPlatformName": "watchsimulator", "WKCompanionAppBundleIdentifier": "other"})
        self.program("widgets", platform="IOSSIMULATOR", archs="x86_64 arm64")
        self.assertRefused("TallySeamWatchWidgets: version 2.3 (1), but the app is 2.3 (10001.1)",
                           f"TallySeamShare: bundle ID {BASE}.sharing, expected {BASE}.share",
                           "TallySeamWatch: DTPlatformName is watchsimulator, expected watchos (device)",
                           f"WKCompanionAppBundleIdentifier is not {BASE}",
                           "TallySeamWidgets: Mach-O build platform is IOSSIMULATOR", "TallySeamWidgets: contains x86_64")

    def test_watch_needs_both_architectures(self):
        self.program("watch", platform="WATCHOS", archs="arm64")
        self.program("watch-widgets", platform="WATCHOS", archs="arm64_32")
        self.assertRefused("TallySeamWatch: architectures are 'arm64', expected arm64_32 as well",
                           "TallySeamWatchWidgets: architectures are 'arm64_32', expected arm64")

    def test_debug_only_code_fails_in_every_part(self):
        for p in cp.PRODUCTS:
            with (self.part(p.key) / p.target).open("a") as f:
                f.write("--tallyseam-watch-demo\n")
        self.assertRefused(*(f"{p.target}: debug-only code" for p in cp.PRODUCTS))

    def test_network_and_bundled_frameworks_fail(self):
        self.program("share", link="/System/Library/Frameworks/WebKit.framework/WebKit")
        self.program("widgets", link="@rpath/Thing.framework/Thing")
        self.assertRefused("TallySeamShare links a networking or cloud framework",
                           "TallySeamWidgets links a library that is not part of the system")

    def test_one_privacy_manifest_in_each_part(self):
        (self.part("watch") / "PrivacyInfo.xcprivacy").unlink()
        for name in ("Second", "Third"):
            shutil.copy(self.app / "PrivacyInfo.xcprivacy", self.part("share") / f"{name}.xcprivacy")
        self.assertRefused("TallySeamWatch has no PrivacyInfo.xcprivacy", "Found 6 privacy manifests, expected one for each of the 5")

    def test_a_share_extension_for_everything_fails(self):
        self.info("share", {"NSExtension": {"NSExtensionPointIdentifier": "com.apple.share-services",
                                            "NSExtensionAttributes": {"NSExtensionActivationRule": "TRUEPREDICATE"}}})
        self.assertRefused("NSExtensionActivationRule is 'TRUEPREDICATE'")
        self.info("share", {"NSExtension": {"NSExtensionPointIdentifier": "com.apple.share-services"}})
        self.assertRefused("NSExtensionActivationRule is 'missing'")

    def test_app_keys_and_icons(self):
        self.info("app", {"ITSAppUsesNonExemptEncryption": True, "NSCameraUsageDescription": ""})
        (self.part("watch") / "Assets.car").write_text("")
        self.assertRefused("ITSAppUsesNonExemptEncryption is 'true'", "Info.plist has no NSCameraUsageDescription",
                           "TallySeamWatch has no AppIcon")

    def test_signature_of_every_part(self):
        for p in cp.PRODUCTS:
            folder = self.part(p.key)
            (folder / "authority").write_text("Apple Development: Example Owner")
            (folder / "team").write_text("ZZZZZ99999")
            (folder / "embedded.mobileprovision").unlink()
            (folder / "signed.plist").write_bytes(plistlib.dumps(profile(p, groups=[])["Entitlements"]))
        self.assertRefused(*(f"{p.target} {message}" for p in cp.PRODUCTS for message in (
            "is not signed with an Apple Distribution certificate", f"is not signed for team {TEAM}",
            "has no embedded.mobileprovision")), script="ci_verify_signature.sh")
        self.assertRefused(*(f"{p.target}: App Groups are []" for p in cp.PRODUCTS), script="ci_verify_signature.sh")
        (self.part("watch") / "broken").touch()
        self.assertRefused("TallySeamWatch: the signature is not valid", script="ci_verify_signature.sh")


if __name__ == "__main__":
    unittest.main()
