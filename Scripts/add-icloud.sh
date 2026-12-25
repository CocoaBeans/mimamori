#!/bin/zsh
# Gives a built Mimamori or Mimamori Companion iCloud: re-signs the app with the entitlements of
# Mimamori's iCloud container and embeds the provisioning profile that allows them. The companion's
# notification service, which opens iCloud's alerts, gets the same first, with a keychain group it
# shares with the app, where the pairings' keys are. Other code nested in the app (the widgets, the
# Live Activity, Sparkle) keeps the signature the build gave it. Each bundle signed this way says so
# in its Info.plist (MimamoriICloudContainer), which is how it knows it may use CloudKit.
#
# Usage: Scripts/add-icloud.sh <app> [--developer-id] [--timestamp]
#
#   --developer-id  use a Developer ID profile, for a release; otherwise a development one
#   --timestamp     have Apple timestamp the signature, as notarization requires
#
# The profile is the newest unexpired one in Xcode's profiles folder
# (~/Library/Developer/Xcode/UserData/Provisioning Profiles, or the older
# ~/Library/MobileDevice/Provisioning Profiles) for the bundle ID that lists the container.
# Download it from the developer website's Profiles page, where the app ID needs the iCloud
# capability with the container. It's signed with a certificate of the profile's in the keychain,
# the bundle's own when the profile has it.
#
# Both apps use the container's Production environment, development builds too, so an iPhone
# built here and the Mac app from a release share one database.
# MIMAMORI_ICLOUD_ENVIRONMENT=Development picks the other, which only development profiles allow.
#
# Exits 3, having changed nothing, when the app is signed ad hoc or no profile fits, so a build that
# can do without iCloud carries on without it. A notification service with no profile is left as
# built, and shows iCloud's pushes as they come.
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
  PLATFORM=OSX APP_ID_KEY=com.apple.application-identifier APS_KEY=com.apple.developer.aps-environment
  info() { echo "$1/Contents/Info.plist" }
  embedded() { echo "$1/Contents/embedded.provisionprofile" }
elif [[ -f "$APP/Info.plist" ]]; then
  PLATFORM=iOS APP_ID_KEY=application-identifier APS_KEY=aps-environment
  info() { echo "$1/Info.plist" }
  embedded() { echo "$1/embedded.mobileprovision" }
else
  echo "Not an app: $APP" >&2
  exit 2
fi
BUDDY=/usr/libexec/PlistBuddy
APP_BUNDLE_ID="$($BUDDY -c 'Print :CFBundleIdentifier' "$(info $APP)")"
TEAM="$(codesign -dvv "$APP" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
if [[ -z $TEAM || $TEAM == "not set" ]]; then
  echo "iCloud: left out, as $APP is signed ad hoc." >&2
  exit 3
fi
# The companion and its notification service share the app's own keychain group: the default
# one of an app without keychain groups, so the pairings kept before stay where they are.
KEYCHAIN_GROUP=""
[[ $PLATFORM == iOS ]] && KEYCHAIN_GROUP="$TEAM.$APP_BUNDLE_ID"

WORK="$(mktemp -d -t mimamori-icloud)"
trap 'rm -rf "$WORK"' EXIT
value() { $BUDDY -c "Print :$2" "$1" 2>/dev/null || true }

# Signs BUNDLE with iCloud; with "check", only finds its profile. Returns 3, having changed
# nothing, when no profile fits.
add_icloud() {
  local bundle="$1" only_check="${2:-}"
  local bundle_id="$($BUDDY -c 'Print :CFBundleIdentifier' "$(info $bundle)")"
  local details="$(codesign -dvv "$bundle" 2>&1)"

  # The newest profile that fits. Development profiles list devices; Developer ID ones all.
  local profile="" profile_plist="$WORK/profile.plist" newest=0 file plist expires
  for file in ~/Library/Developer/Xcode/UserData/Provisioning\ Profiles/*(N) ~/Library/MobileDevice/Provisioning\ Profiles/*(N); do
    plist="$WORK/candidate.plist"
    security cms -D -i "$file" > "$plist" 2>/dev/null || continue
    [[ "$(value $plist "Entitlements:$APP_ID_KEY")" == "$TEAM.$bundle_id" ]] || continue
    [[ "$(value $plist Platform)" == *$PLATFORM* ]] || continue
    # PlistBuddy prints an array an item a line: the container's whole name is on one.
    [[ "$(value $plist "Entitlements:com.apple.developer.icloud-container-identifiers")" == *" $CONTAINER"$'\n'* ]] || continue
    [[ "$(value $plist "Entitlements:com.apple.developer.icloud-container-environment")" == *$ENVIRONMENT* ]] || continue
    if (( DEVELOPER_ID )); then
      [[ "$(value $plist ProvisionsAllDevices)" == true ]] || continue
    else
      [[ -n "$(value $plist ProvisionedDevices)" ]] || continue
    fi
    expires="$(date -j -f '%a %b %d %T %Z %Y' "$(value $plist ExpirationDate)" +%s 2>/dev/null || echo 0)"
    (( expires > $(date +%s) && expires > newest )) || continue
    newest=$expires profile="$file"
    cp "$plist" "$profile_plist"
  done
  if [[ -z $profile ]]; then
    echo "iCloud: left out of $bundle_id, with no $( (( DEVELOPER_ID )) && echo "Developer ID" || echo development) profile for it listing $CONTAINER ($ENVIRONMENT) in Xcode's profiles folder." >&2
    return 3
  fi
  [[ -z $only_check ]] || return 0

  # A certificate of the profile's with its private key in the keychain, the bundle's own if it can.
  rm -f "$WORK"/current*(N)
  codesign -d --extract-certificates="$WORK/current" "$bundle" >/dev/null 2>&1 || true
  local current="$(shasum -a 1 < "$WORK/current0" 2>/dev/null | cut -d' ' -f1 | tr a-f A-F)"
  local identities="$(security find-identity -v -p codesigning)"
  local identity="" sha i
  for (( i = 0; ; i++ )); do
    $BUDDY -c "Print :DeveloperCertificates:$i" "$profile_plist" > "$WORK/certificate" 2>/dev/null || break
    # PlistBuddy prints data as is, with a newline after it.
    sha="$(head -c $(( $(wc -c < "$WORK/certificate") - 1 )) "$WORK/certificate" | shasum -a 1 | cut -d' ' -f1 | tr a-f A-F)"
    [[ $identities == *" $sha "* ]] || continue
    if [[ $sha == "$current" || -z $identity ]]; then identity=$sha; fi
  done
  if [[ -z $identity ]]; then
    echo "iCloud: none of the certificates in \"$(value $profile_plist Name)\" is in the keychain." >&2
    exit 1
  fi

  # The bundle's entitlements as built, with iCloud's added.
  local entitlements="$WORK/entitlements.plist"
  codesign -d --entitlements - --xml "$bundle" > "$entitlements" 2>/dev/null || true
  [[ -s $entitlements ]] || plutil -create xml1 "$entitlements"
  set_entitlement() {
    $BUDDY -c "Delete :$1" "$entitlements" >/dev/null 2>&1 || true
    $BUDDY -c "Add :$1 $2 ${3:-}" "$entitlements"
  }
  set_entitlement "$APP_ID_KEY" string "$TEAM.$bundle_id"
  set_entitlement com.apple.developer.team-identifier string "$TEAM"
  local aps="$(value $profile_plist "Entitlements:$APS_KEY")"
  [[ -n $aps ]] && set_entitlement "$APS_KEY" string "$aps"
  set_entitlement com.apple.developer.icloud-container-environment string "$ENVIRONMENT"
  set_entitlement com.apple.developer.icloud-container-identifiers array
  $BUDDY -c "Add :com.apple.developer.icloud-container-identifiers:0 string $CONTAINER" "$entitlements"
  set_entitlement com.apple.developer.icloud-services array
  $BUDDY -c "Add :com.apple.developer.icloud-services:0 string CloudKit" "$entitlements"
  # iOS installs nothing whose profile lacks an App Group it claims, so an iPhone app goes without
  # the one it shares with its widgets, and they without agents, until its profile has it.
  if [[ $PLATFORM == iOS ]]; then
    local groups=com.apple.security.application-groups group
    group="$(value $entitlements "$groups:0")"
    if [[ -n $group && "$(value $profile_plist "Entitlements:$groups")" != *" $group"$'\n'* ]]; then
      $BUDDY -c "Delete :$groups" "$entitlements"
      echo "Widgets: \"$(value $profile_plist Name)\" doesn't list $group, so $bundle_id can't share its agents with its widgets. Add the App Group to the app ID, then make and download the profile again." >&2
    fi
  fi
  if [[ -n $KEYCHAIN_GROUP ]]; then
    set_entitlement keychain-access-groups array
    $BUDDY -c "Add :keychain-access-groups:0 string $KEYCHAIN_GROUP" "$entitlements"
  fi

  # Says it may use CloudKit, as the bundle can't read its own entitlements on iOS.
  $BUDDY -c "Delete :MimamoriICloudContainer" "$(info $bundle)" >/dev/null 2>&1 || true
  $BUDDY -c "Add :MimamoriICloudContainer string $CONTAINER" "$(info $bundle)"

  local options=()
  [[ $details == *flags=*runtime* ]] && options+=(--options runtime)
  (( TIMESTAMP )) && options+=(--timestamp) || options+=(--timestamp=none)
  cp "$profile" "$(embedded $bundle)"
  codesign --force --sign "$identity" "${options[@]}" --entitlements "$entitlements" "$bundle" 2>&1 \
    | grep -v 'replacing existing signature' >&2 || true
  codesign --verify --strict "$bundle"
  echo "iCloud: $CONTAINER ($ENVIRONMENT) for $bundle_id, with \"$(value $profile_plist Name)\"" >&2
}

# The notification service first, since the app's signature covers it, once the app's profile
# is known to be there. The app goes on without it.
add_icloud "$APP" check
SERVICE="$APP/PlugIns/MimamoriNotificationService.appex"
if [[ $PLATFORM == iOS && -d $SERVICE ]]; then
  add_icloud "$SERVICE" || [[ $? == 3 ]]
fi
add_icloud "$APP"
