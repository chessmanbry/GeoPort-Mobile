"""Package an unsigned Release build and its SideStore source. Run via build-unsigned.sh."""
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parent
APP = ROOT / "build/DerivedData/Build/Products/Release-iphoneos/Locus.app"
REPO = "https://github.com/chessmanbry/GeoPort-Mobile"
IDENTIFIER = "org.geoport.mobile.preview"
SOURCE = REPO + "/releases/latest/download/source.json"


def require(condition, error):
    if not condition:
        raise SystemExit(error)


def main():
    info = plistlib.loads((APP / "Info.plist").read_bytes())
    version = info["CFBundleShortVersionString"]
    require(re.fullmatch(r"[0-9]{1,5}\.[0-9]{1,5}\.[0-9]{1,5}", version), "Invalid version")
    require(info["CFBundleIdentifier"] == IDENTIFIER, "Unexpected bundle ID")
    require(info["CFBundleExecutable"] == "Locus" and os.access(APP / "Locus", os.X_OK), "Missing executable")
    require(info["CFBundleSupportedPlatforms"] == ["iPhoneOS"], "Build for an iPhone, not a Simulator")
    require(not (APP / "_CodeSignature").exists(), "Use an unsigned release build")
    require((APP / "PrivacyInfo.xcprivacy").is_file(), "Missing privacy manifest")
    intents = json.loads((APP / "Metadata.appintents/extract.actionsdata").read_bytes())["actions"]
    required = {"RenewalNeededIntent", "ConfirmRenewalIntent", "CheckUpdateIntent", "DownloadUpdateIntent"}
    require(required.issubset(intents), "Missing Shortcuts actions")
    out = ROOT / "outputs" / ("v" + version)
    out.mkdir(parents=True, exist_ok=True)
    ipa = out / f"GeoPort-Mobile-{version}.ipa"
    files = sorted(APP.rglob("*"))
    for file in files:
        name = file.name.lower()
        require(not file.is_symlink(), "Unexpected symlink")
        require(not name.endswith((".mobileprovision", ".p8", ".p12", ".key", ".pem", ".mobiledevicepairing",
                                   ".mobiledevicepair", ".xcconfig", ".entitlements")) and
                not ("pairing" in name and name.endswith(".plist")), "Unexpected private file")
    # Normal Xcode build products can retain local object-file paths in the debug map.
    # Strip that map from the packaged copy only, before SideStore signs it.
    with tempfile.TemporaryDirectory() as work:
        executable = Path(work) / "Locus"
        subprocess.run(["xcrun", "strip", "-S", "-o", str(executable), str(APP / "Locus")], check=True)
        executable.chmod(0o755)
        require(str(Path.home()).encode() + b"/" not in executable.read_bytes(), "Local build path found")
        with zipfile.ZipFile(ipa, "w", zipfile.ZIP_DEFLATED) as archive:
            for file in files:
                if file.is_file():
                    payload = executable if file == APP / "Locus" else file
                    archive.write(payload, Path("Payload/Locus.app") / file.relative_to(APP))
            archive.write(ROOT / "LICENSE", "Payload/Locus.app/Locus-LICENSE.txt")
    with zipfile.ZipFile(ipa) as archive:
        require(archive.testzip() is None, "IPA ZIP integrity error")
        require(archive.getinfo("Payload/Locus.app/Locus").external_attr >> 16 & 0o111, "Not executable")

    assets = f"{REPO}/releases/download/v{version}"
    icon = out / "GeoPort.png"
    compiled_icon = APP / "AppIcon60x60@2x.png"
    if compiled_icon.read_bytes()[12:16] == b"CgBI":
        # Export the Xcode-optimized app icon in portable PNG format for the source.
        with tempfile.TemporaryDirectory() as work:
            png = Path(work) / "icon.png"
            subprocess.run(["xcrun", "pngcrush", "-q", "-revert-iphone-optimizations",
                            str(compiled_icon), str(png)], check=True)
            shutil.copyfile(png, icon)
    else:
        shutil.copyfile(compiled_icon, icon)
    require(icon.read_bytes()[12:16] == b"IHDR", "Invalid catalog PNG")
    sha = hashlib.sha256(ipa.read_bytes()).hexdigest()
    require(0 < ipa.stat().st_size <= 80 * 1024 * 1024, "Unexpected IPA size")
    (out / "SHA256SUMS.txt").write_text(f"{sha}  {ipa.name}\n")
    item = {
        "version": version,
        "date": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "downloadURL": f"{assets}/{ipa.name}",
        "size": ipa.stat().st_size,
        "sha256": sha,
        "minOSVersion": info["MinimumOSVersion"],
        "localizedDescription": os.environ.get("RELEASE_SUMMARY", "更新 GeoPort Mobile 測試版，安裝前請先停止定位模擬。"),
    }
    listing = {
        "name": "GeoPort Mobile",
        "bundleIdentifier": IDENTIFIER,
        "developerName": "chessmanbry",
        "subtitle": "繁體中文 iPhone 定位測試工具",
        "localizedDescription": "在自己的開發裝置測試定點、步行與單車路線。定位通道需要另行配對和 LocalDevVPN。內建效期提醒及捷徑動作。",
        "iconURL": f"{assets}/{icon.name}",
        "tintColor": "#5656CE",
        "versions": [item],
        "appPermissions": {
            "entitlements": list(plistlib.loads((ROOT / "Locus/Resources/Locus.entitlements").read_bytes())),
            "privacy": {k: v for k, v in info.items() if k.endswith("UsageDescription")},
        },
    }
    source = {"name": "GeoPort Mobile", "identifier": "com.chessmanbry.geoport.source",
              "sourceURL": SOURCE, "website": REPO, "iconURL": listing["iconURL"],
              "apps": [listing], "news": []}
    (out / "source.json").write_text(json.dumps(source, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    shutil.copyfile(ipa, ROOT / "outputs/GeoPort-Mobile-unsigned.ipa")
    print(f"{ipa.name}  {item['size']} bytes  SHA256 {sha}")


if __name__ == "__main__":
    main()
