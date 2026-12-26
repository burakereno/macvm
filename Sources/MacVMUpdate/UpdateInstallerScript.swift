import Foundation

/// One installer implementation, passed only positional arguments.
enum UpdateInstallerScript {
    static let source = #"""
#!/bin/bash
set -euo pipefail
WORK=$1
TARGET=$2
VERSION=$3
SHA256=$4
BUNDLE_ID=$5
TEAM_ID=$6
PARENT_PID=$7
DMG="$WORK/MacVM.dmg"
MOUNT="$WORK/mount"
STAGING=''
BACKUP_APP=''
MOUNTED=0
REPLACED=0
launchConfirmation=0
stop_unconfirmed_app() {
    local candidate command
    # Match the complete executable path, never a user-controlled regex.
    for candidate in $(/usr/bin/pgrep -x MacVM || true); do
        command=$(/bin/ps -p "$candidate" -o comm= 2>/dev/null || true)
        [[ "$command" == "$TARGET/Contents/MacOS/MacVM" ]] || continue
        /bin/kill -TERM "$candidate" 2>/dev/null || true
        for ((j=0; j<20; j++)); do
            if ! /bin/kill -0 "$candidate" 2>/dev/null; then break; fi
            /bin/sleep 0.25
        done
        command=$(/bin/ps -p "$candidate" -o comm= 2>/dev/null || true)
        if [[ "$command" == "$TARGET/Contents/MacOS/MacVM" ]]; then
            /bin/kill -KILL "$candidate" 2>/dev/null || true
        fi
    done
}
cleanup_and_rollback() {
    local result=$?
    if [[ "$MOUNTED" == 1 ]]; then /usr/bin/hdiutil detach "$MOUNT" -quiet -force || true; fi
    if [[ "$REPLACED" == 1 && "$launchConfirmation" == 0 && -d "$BACKUP_APP" ]]; then
        stop_unconfirmed_app
        if [[ -d "$TARGET" ]]; then /bin/mv "$TARGET" "$STAGING/failed.app"; fi
        /bin/mv "$BACKUP_APP" "$TARGET"
        /usr/bin/open -n "$TARGET" || true
    fi
    if [[ -n "$STAGING" && -d "$STAGING" && ( "$launchConfirmation" == 1 || ! -d "$BACKUP_APP" ) ]]; then /bin/rm -r "$STAGING"; fi
    if [[ -d "$WORK" ]]; then /bin/rm -r "$WORK"; fi
    exit "$result"
}
trap cleanup_and_rollback EXIT
trap 'exit 130' INT TERM
[[ "$TEAM_ID" == '66K3EFBVB6' && "$BUNDLE_ID" == 'com.burakerenoglu.macvm' ]]
[[ "$PARENT_PID" =~ ^[0-9]+$ && "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$SHA256" =~ ^[a-f0-9]{64}$ ]]
[[ -d "$WORK" && ! -L "$WORK" && -d "$TARGET" && ! -L "$TARGET" && "${TARGET##*/}" == MacVM.app ]]
# Process paths use physical parents (for example /private/var on macOS).
TARGET="$(cd "$TARGET" && /bin/pwd -P)"
! /usr/bin/pgrep -x MacVMRunner >/dev/null
[[ "$(/usr/bin/shasum -a 256 "$DMG" | /usr/bin/awk '{print $1}')" == "$SHA256" ]]
/usr/bin/codesign --verify --strict -R "=anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"66K3EFBVB6\"" --verbose=2 "$DMG"
[[ "$(/usr/bin/codesign -dv --verbose=4 "$DMG" 2>&1 | /usr/bin/sed -n 's/^TeamIdentifier=//p')" == "$TEAM_ID" ]]
/usr/sbin/spctl --assess --type open --context context:primary-signature "$DMG"
/bin/mkdir "$MOUNT"
/usr/bin/hdiutil attach "$DMG" -readonly -nobrowse -quiet -mountpoint "$MOUNT"
MOUNTED=1
STAGED_APP_SOURCE="$MOUNT/MacVM.app"
[[ -d "$STAGED_APP_SOURCE" && ! -L "$STAGED_APP_SOURCE" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$STAGED_APP_SOURCE/Contents/Info.plist")" == "$BUNDLE_ID" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$STAGED_APP_SOURCE/Contents/Info.plist")" == "$VERSION" ]]
[[ -x "$STAGED_APP_SOURCE/Contents/MacOS/MacVM" ]]
REQUIREMENT="anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and identifier \"$BUNDLE_ID\" and certificate leaf[subject.OU] = \"$TEAM_ID\""
/usr/bin/codesign --verify --deep --strict --verbose=2 -R="$REQUIREMENT" "$STAGED_APP_SOURCE"
SIGNATURE="$(/usr/bin/codesign -dv --verbose=4 "$STAGED_APP_SOURCE" 2>&1)"
[[ "$SIGNATURE" == *"TeamIdentifier=$TEAM_ID"* && "$SIGNATURE" == *runtime* ]]
/usr/sbin/spctl --assess --type execute --verbose=4 "$STAGED_APP_SOURCE"
STAGING=$(/usr/bin/mktemp -d "$(/usr/bin/dirname "$TARGET")/.MacVM-update.XXXXXX")
/bin/chmod 700 "$STAGING"
/usr/bin/ditto "$STAGED_APP_SOURCE" "$STAGING/MacVM.app"
/usr/bin/codesign --verify --deep --strict -R="$REQUIREMENT" "$STAGING/MacVM.app"
/usr/sbin/spctl --assess --type execute --verbose=4 "$STAGING/MacVM.app"
[[ "$(/usr/bin/codesign -dv --verbose=4 "$STAGING/MacVM.app" 2>&1 | /usr/bin/sed -n 's/^TeamIdentifier=//p')" == "$TEAM_ID" ]]
BACKUP_APP="$STAGING/previous.app"
# The old app stays intact throughout download, assessment and staging.
/usr/bin/touch "$WORK/ready"
for ((i=0; i<120; i++)); do
    if [[ -f "$WORK/quit-approved" ]]; then break; fi
    /bin/sleep 0.5
done
[[ -f "$WORK/quit-approved" ]] || exit 1
for ((i=0; i<120; i++)); do
    if ! /bin/kill -0 "$PARENT_PID" 2>/dev/null; then break; fi
    /bin/sleep 0.5
done
! /bin/kill -0 "$PARENT_PID" 2>/dev/null || exit 1
! /usr/bin/pgrep -x MacVMRunner >/dev/null || exit 1
/bin/mv "$TARGET" "$BACKUP_APP"
REPLACED=1
/bin/mv "$STAGING/MacVM.app" "$TARGET"
nonce="${WORK##*/MacVM-update-}"
/usr/bin/open -n "$TARGET" --args --macvm-update-confirm "$nonce"
receipt="$WORK/started"
for ((i=0; i<60; i++)); do
    [[ -f "$receipt" ]] && break
    /bin/sleep 0.5
done
[[ -f "$receipt" && ! -L "$receipt" ]] || exit 1
{ read -r token; read -r version; IFS= read -r path; read -r pid; } < "$receipt"
[[ "$token" == "$nonce" && "$version" == "$VERSION" && "$path" == "$TARGET" ]] || exit 1
[[ "$pid" =~ ^[1-9][0-9]*$ && "$pid" != "$PARENT_PID" ]] || exit 1
confirmedPID="$pid"
startedAt=$(/bin/ps -ww -p "$pid" -o lstart=)
[[ -n "$startedAt" ]] || exit 1
for ((i=0; i<=10; i++)); do
    [[ "$(/bin/ps -ww -p "$confirmedPID" -o lstart=)" == "$startedAt" ]] || exit 1
    [[ "$(/bin/ps -ww -p "$pid" -o comm=)" == "$TARGET/Contents/MacOS/MacVM" ]] || exit 1
    /bin/sleep 0.5
done
launchConfirmation=1

"""#
}
