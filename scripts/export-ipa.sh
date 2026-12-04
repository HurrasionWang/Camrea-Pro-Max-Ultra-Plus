#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [ "$(uname -s)" != Darwin ] || ! command -v xcodebuild >/dev/null; then
  echo '需要带 iOS SDK 的 Xcode。请在 GitHub Actions 的 macOS 运行器执行。' >&2
  exit 69
fi
sdk_version=$(xcrun --sdk iphoneos --show-sdk-version)
if [ "${sdk_version%%.*}" -lt 26 ]; then
  echo '当前 Xcode 的 iOS SDK 低于 26。' >&2
  exit 69
fi
if [ -z "${IOS_CERTIFICATE_BASE64:-}" ] || [ -z "${IOS_PROFILE_BASE64:-}" ]; then
  echo '请先配置 IOS_CERTIFICATE_BASE64 和 IOS_PROFILE_BASE64。' >&2
  exit 78
fi

umask 077
signing_dir=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/camrea-signing.XXXXXX")
signing_keychain="$signing_dir/signing.keychain-db"
profile_copy=''
original_keychains=()
while IFS= read -r keychain; do original_keychains+=("$keychain"); done < <(
  security list-keychains -d user | sed -E 's/^[[:space:]]*"(.*)"[[:space:]]*$/\1/'
)
cleanup() {
  security list-keychains -d user -s ${original_keychains[@]+"${original_keychains[@]}"} >/dev/null 2>&1 || true
  security delete-keychain "$signing_keychain" >/dev/null 2>&1 || true
  if [ -n "$profile_copy" ]; then rm -f "$profile_copy"; fi
  rm -rf "$signing_dir"
}
trap cleanup EXIT

printf '%s' "$IOS_CERTIFICATE_BASE64" | base64 -D > "$signing_dir/certificate.p12"
printf '%s' "$IOS_PROFILE_BASE64" | base64 -D > "$signing_dir/signing.mobileprovision"
unset IOS_CERTIFICATE_BASE64 IOS_PROFILE_BASE64
security cms -D -i "$signing_dir/signing.mobileprovision" -o "$signing_dir/profile.plist"
keychain_password=$(openssl rand -hex 24)
security create-keychain -p "$keychain_password" "$signing_keychain"
security set-keychain-settings -lut 3600 "$signing_keychain"
security unlock-keychain -p "$keychain_password" "$signing_keychain"
security import "$signing_dir/certificate.p12" -k "$signing_keychain" \
  -P "${IOS_CERTIFICATE_PASSWORD:-}" -T /usr/bin/codesign -T /usr/bin/security >/dev/null
unset IOS_CERTIFICATE_PASSWORD
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$keychain_password" "$signing_keychain" >/dev/null
unset keychain_password
security list-keychains -d user -s "$signing_keychain" ${original_keychains[@]+"${original_keychains[@]}"}
security find-identity -v -p codesigning "$signing_keychain" > "$signing_dir/identities.txt"

python3 - "$signing_dir" <<'PY'
import datetime
import hashlib
import os
import plistlib
import re
import sys
import uuid
from pathlib import Path

directory = Path(sys.argv[1])
profile = plistlib.loads((directory / "profile.plist").read_bytes())
if profile["ExpirationDate"] <= datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None):
    sys.exit("签名描述文件已过期。")
if "iOS" not in profile.get("Platform", []) or not profile.get("ProvisionedDevices"):
    sys.exit("请使用包含目标 iPhone 的 iOS Ad Hoc 或 Development 描述文件。")

teams = profile.get("TeamIdentifier", [])
team = teams[0] if teams else ""
if not re.fullmatch(r"[A-Z0-9]{10}", team):
    sys.exit("描述文件缺少有效的 Team ID。")
profile_id = str(uuid.UUID(profile["UUID"])).upper()
entitlements = profile["Entitlements"]
_, separator, pattern = entitlements.get("application-identifier", "").partition(".")
if not separator or not pattern:
    sys.exit("描述文件缺少有效的 App ID。")
bundle_id = os.environ.get("IOS_BUNDLE_ID", "").strip()
if pattern.endswith("*"):
    if not bundle_id or not bundle_id.startswith(pattern[:-1]):
        sys.exit("通配符描述文件需要在运行界面填写一个匹配的 Bundle ID。")
elif bundle_id and bundle_id != pattern:
    sys.exit("填写的 Bundle ID 与描述文件中的 App ID 不匹配。")
else:
    bundle_id = pattern
if not re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", bundle_id):
    sys.exit("Bundle ID 格式无效。")

identities = (directory / "identities.txt").read_text()
fingerprints = re.findall(r"^\s*\d+\) ([A-Fa-f0-9]{40})\s", identities, re.MULTILINE)
allowed = {hashlib.sha1(cert).hexdigest().upper() for cert in profile.get("DeveloperCertificates", [])}
certificate = next((fingerprint for fingerprint in fingerprints if fingerprint.upper() in allowed), "")
if not certificate:
    sys.exit("P12 中没有描述文件认可的有效签名身份。请检查证书、私钥和描述文件是否匹配。")
method = "debugging" if entitlements.get("get-task-allow") else "release-testing"
(directory / "signing-values.txt").write_text("\n".join([team, profile_id, bundle_id, certificate]) + "\n")
options = {
    "method": method,
    "destination": "export",
    "signingStyle": "manual",
    "signingCertificate": certificate,
    "teamID": team,
    "provisioningProfiles": {bundle_id: profile_id},
    "thinning": "<none>",
}
(directory / "ExportOptions.plist").write_bytes(plistlib.dumps(options))
print("描述文件有效，签名证书匹配。")
PY

{
  read -r team_id
  read -r profile_id
  read -r bundle_id
  read -r certificate_sha
} < "$signing_dir/signing-values.txt"
profile_directory="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
mkdir -p "$profile_directory"
profile_destination="$profile_directory/$profile_id.mobileprovision"
if [ ! -e "$profile_destination" ]; then
  cp "$signing_dir/signing.mobileprovision" "$profile_destination"
  profile_copy="$profile_destination"
fi

xcodebuild -project LumaCamera.xcodeproj -scheme LumaCamera -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$signing_dir/Camrea.xcarchive" \
  CODE_SIGN_STYLE=Manual "DEVELOPMENT_TEAM=$team_id" "PRODUCT_BUNDLE_IDENTIFIER=$bundle_id" \
  "PROVISIONING_PROFILE_SPECIFIER=$profile_id" "CODE_SIGN_IDENTITY=$certificate_sha" \
  "CURRENT_PROJECT_VERSION=${GITHUB_RUN_NUMBER:-1}" archive
xcodebuild -exportArchive -archivePath "$signing_dir/Camrea.xcarchive" \
  -exportOptionsPlist "$signing_dir/ExportOptions.plist" -exportPath "$signing_dir/export"

shopt -s nullglob
ipas=("$signing_dir"/export/*.ipa)
if [ "${#ipas[@]}" -ne 1 ]; then
  echo 'Xcode 未导出唯一的 IPA。' >&2
  exit 1
fi
ditto -x -k "${ipas[0]}" "$signing_dir/verify"
apps=("$signing_dir"/verify/Payload/*.app)
if [ "${#apps[@]}" -ne 1 ]; then
  echo 'IPA 内未找到唯一的 App。' >&2
  exit 1
fi
codesign --verify --deep --strict "${apps[0]}"
test -s "${apps[0]}/embedded.mobileprovision"
actual_bundle_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${apps[0]}/Info.plist")
test "$actual_bundle_id" = "$bundle_id"
mkdir -p build/ipa
cp "${ipas[0]}" build/ipa/Camrea-Pro-Max-Ultra-Plus.ipa
echo 'IPA 已导出并通过代码签名验证。'
