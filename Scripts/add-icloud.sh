#!/bin/zsh
# Gives a built Mimamori or Mimamori Companion iCloud: re-signs the app with the entitlements of
# Mimamori's iCloud container and embeds the provisioning profile that allows them. Code nested in
# the app (the widgets, the Live Activity, Sparkle) keeps the signature the build gave it.
#
# Usage: Scripts/add-icloud.sh <app> [--developer-id] [--timestamp]
#
#   --developer-id  use a Developer ID profile, for a release; otherwise a development one
#   --timestamp     have Apple timestamp the signature, as notarization requires
#
# The profile is the newest unexpired one in Xcode's profiles folder
# (~/Library/Developer/Xcode/UserData/Provisioning Profiles, or the older
# ~/Library/MobileDevice/Provisioning Profiles) for the app's bundle ID that lists the container.
# Download it from the developer website's Profiles page, where the app ID needs the iCloud
# capability with the container. It's signed with a certificate of the profile's in the keychain,
# the app's own when the profile has it.
#
# Both apps use the container's Production environment, development builds too, so an iPhone
# built here and the Mac app from a release share one database.
# MIMAMORI_ICLOUD_ENVIRONMENT=Development picks the other, which only development profiles allow.
#
# Exits 3, having changed nothing, when the app is signed ad hoc or no profile fits, so a build that
# can do without iCloud carries on without it.
set -euo pipefail

CONTAINER=iCloud.com.kevinross.Mimamori
ENVIRONMENT="${MIMAMORI_ICLOUD_ENVIRONMENT:-Production}"
APP="${1:?usage: $0 <app> [--developer-id] [--timestamp]}"
shift
DEVELOPER_ID=0 TIMESTAMP=0
while (( $# )); do
  case "$1" in
    --developer-id) DEVELOPER_ID=1 ;;
    --timestamp) TIMESTAMP=1 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

# The Mac and iPhone name the same things differently.
if [[ -f "$APP/Contents/Info.plist" ]]; then
  INFO="$APP/Contents/Info.plist" EMBEDDED="$APP/Contents/embedded.provisionprofile" PLATFORM=OSX
  APP_ID_KEY=com.apple.application-identifier APS_KEY=com.apple.developer.aps-environment
elif [[ -f "$APP/Info.plist" ]]; then
  INFO="$APP/Info.plist" EMBEDDED="$APP/embedded.mobileprovision" PLATFORM=iOS
  APP_ID_KEY=application-identifier APS_KEY=aps-environment
else
  echo "Not an app: $APP" >&2
  exit 2
fi
BUDDY=/usr/libexec/PlistBuddy
BUNDLE_ID="$($BUDDY -c 'Print :CFBundleIdentifier' "$INFO")"
DETAILS="$(codesign -dvv "$APP" 2>&1)"
TEAM="$(sed -n 's/^TeamIdentifier=//p' <<< "$DETAILS")"
if [[ -z $TEAM || $TEAM == "not set" ]]; then
  echo "iCloud: left out, as $APP is signed ad hoc." >&2
  exit 3
fi

WORK="$(mktemp -d -t mimamori-icloud)"
trap 'rm -rf "$WORK"' EXIT
value() { $BUDDY -c "Print :$2" "$1" 2>/dev/null || true }

# The newest profile that fits.
PROFILE="" PROFILE_PLIST="" NEWEST=0
for file in ~/Library/Developer/Xcode/UserData/Provisioning\ Profiles/*(N) ~/Library/MobileDevice/Provisioning\ Profiles/*(N); do
  plist="$WORK/candidate.plist"
  security cms -D -i "$file" > "$plist" 2>/dev/null || continue
  [[ "$(value $plist "Entitlements:$APP_ID_KEY")" == "$TEAM.$BUNDLE_ID" ]] || continue
  [[ "$(value $plist Platform)" == *$PLATFORM* ]] || continue
  # PlistBuddy prints an array an item a line: the container's whole name is on one.
  [[ "$(value $plist "Entitlements:com.apple.developer.icloud-container-identifiers")" == *" $CONTAINER"$'\n'* ]] || continue
  [[ "$(value $plist "Entitlements:com.apple.developer.icloud-container-environment")" == *$ENVIRONMENT* ]] || continue
  all_devices="$(value $plist ProvisionsAllDevices)"
  if (( DEVELOPER_ID )); then
    [[ $all_devices == true ]] || continue
  else
    [[ $all_devices != true && "$(value $plist "Entitlements:$APS_KEY")" == development ]] || continue
  fi
  expires="$(date -j -f '%a %b %d %T %Z %Y' "$(value $plist ExpirationDate)" +%s 2>/dev/null || echo 0)"
  (( expires > $(date +%s) && expires > NEWEST )) || continue
  NEWEST=$expires PROFILE="$file" PROFILE_PLIST="$WORK/profile.plist"
  cp "$plist" "$PROFILE_PLIST"
done
if [[ -z $PROFILE ]]; then
  echo "iCloud: left out, with no $( (( DEVELOPER_ID )) && echo "Developer ID" || echo development) profile for $BUNDLE_ID listing $CONTAINER ($ENVIRONMENT) in Xcode's profiles folder." >&2
  exit 3
fi

# A certificate of the profile's with its private key in the keychain, the app's own if it can.
codesign -d --extract-certificates="$WORK/current" "$APP" >/dev/null 2>&1 || true
CURRENT="$(shasum -a 1 < "$WORK/current0" 2>/dev/null | cut -d' ' -f1 | tr a-f A-F)"
IDENTITIES="$(security find-identity -v -p codesigning)"
IDENTITY=""
for (( i = 0; ; i++ )); do
  $BUDDY -c "Print :DeveloperCertificates:$i" "$PROFILE_PLIST" > "$WORK/certificate" 2>/dev/null || break
  # PlistBuddy prints data as is, with a newline after it.
  sha="$(head -c $(( $(wc -c < "$WORK/certificate") - 1 )) "$WORK/certificate" | shasum -a 1 | cut -d' ' -f1 | tr a-f A-F)"
  [[ $IDENTITIES == *" $sha "* ]] || continue
  if [[ $sha == "$CURRENT" || -z $IDENTITY ]]; then IDENTITY=$sha; fi
done
if [[ -z $IDENTITY ]]; then
  echo "iCloud: none of the certificates in \"$(value $PROFILE_PLIST Name)\" is in the keychain." >&2
  exit 1
fi

# The app's entitlements as built, with iCloud's added.
ENTITLEMENTS="$WORK/entitlements.plist"
codesign -d --entitlements - --xml "$APP" > "$ENTITLEMENTS" 2>/dev/null || true
[[ -s $ENTITLEMENTS ]] || plutil -create xml1 "$ENTITLEMENTS"
set_entitlement() {
  $BUDDY -c "Delete :$1" "$ENTITLEMENTS" >/dev/null 2>&1 || true
  $BUDDY -c "Add :$1 $2 ${3:-}" "$ENTITLEMENTS"
}
set_entitlement "$APP_ID_KEY" string "$TEAM.$BUNDLE_ID"
set_entitlement com.apple.developer.team-identifier string "$TEAM"
set_entitlement "$APS_KEY" string "$(value $PROFILE_PLIST "Entitlements:$APS_KEY")"
set_entitlement com.apple.developer.icloud-container-environment string "$ENVIRONMENT"
set_entitlement com.apple.developer.icloud-container-identifiers array
$BUDDY -c "Add :com.apple.developer.icloud-container-identifiers:0 string $CONTAINER" "$ENTITLEMENTS"
set_entitlement com.apple.developer.icloud-services array
$BUDDY -c "Add :com.apple.developer.icloud-services:0 string CloudKit" "$ENTITLEMENTS"

OPTIONS=()
[[ $DETAILS == *flags=*runtime* ]] && OPTIONS+=(--options runtime)
(( TIMESTAMP )) && OPTIONS+=(--timestamp) || OPTIONS+=(--timestamp=none)
cp "$PROFILE" "$EMBEDDED"
codesign --force --sign "$IDENTITY" "${OPTIONS[@]}" --entitlements "$ENTITLEMENTS" "$APP" 2>&1 | grep -v 'replacing existing signature' >&2 || true
codesign --verify --strict "$APP"
echo "iCloud: $CONTAINER ($ENVIRONMENT), with \"$(value $PROFILE_PLIST Name)\"" >&2
