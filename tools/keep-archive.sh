#!/usr/bin/env bash
# tools/keep-archive.sh ios|macos <Ferry.xcarchive> — keeps a copy of a build's archive, whose dSYMs are what make that
# build's crash reports readable. ios/build.sh runs it after an upload, macos/build.sh after a release; by hand, it
# keeps one they couldn't.
#
# It goes where Xcode keeps its own, ~/Library/Developer/Xcode/Archives/<day made>/, so Organizer lists it and a build
# made in a scratch copy of the repo doesn't lose it with the copy. The name has the platform, version and build number:
# Ferry-iOS-1.0.0-278.xcarchive. One already there is never replaced: the same commit built again makes new dSYMs, and
# both builds may be out, so the later one gets -2.
# FERRY_ARCHIVES is another place to keep it in, for trying this without leaving a test build among the real ones.
set -euo pipefail

case "${1:-}" in
  ios) platform=iOS ;;
  macos) platform=macOS ;;
  *) echo "usage: tools/keep-archive.sh ios|macos <Ferry.xcarchive>" >&2; exit 2 ;;
esac
platform_arg="$1"
archive="${2:?the archive to keep}"
root="${FERRY_ARCHIVES:-$HOME/Library/Developer/Xcode/Archives}"
partial=""

# The build itself is finished and sent by now, so this says that only the copy is missing, and how to make it
fail() {
  [ -z "$partial" ] || rm -rf "$partial" || true
  {
    echo "WARNING: the build is fine, but its archive was NOT kept: $1"
    echo "         Without it this build's crash reports can't be read, and the next build replaces it. It is still in"
    echo "         $archive"
    echo "         Keep it with: tools/keep-archive.sh $platform_arg \"$archive\""
  } >&2
  exit 1
}
trap 'fail "interrupted"' INT TERM

info() { plutil -extract "$1" raw -o - "$archive/Info.plist" 2>/dev/null; }
version=$(info ApplicationProperties.CFBundleShortVersionString) || fail "its Info.plist has no version"
build=$(info ApplicationProperties.CFBundleVersion) || fail "its Info.plist has no build number"
created=$(info CreationDate) || fail "its Info.plist has no date"
dsym=dSYMs/Ferry.app.dSYM/Contents/Resources/DWARF/Ferry
[ -s "$archive/$dsym" ] || fail "it has no dSYM for Ferry.app"

dir="$root/${created%%T*}"
name="Ferry-$platform-$version-$build"
mkdir -p "$dir" || fail "couldn't make $dir"
# Copied under another name first: a copy cut short never looks like a kept archive
partial="$dir/.$name.$$.partial"
ditto "$archive" "$partial" || fail "couldn't copy it to $dir"
cmp -s "$archive/$dsym" "$partial/$dsym" || fail "the copy's dSYM isn't the same"
kept="$dir/$name.xcarchive"
n=2
while [ -e "$kept" ]; do kept="$dir/$name-$n.xcarchive"; n=$((n + 1)); done
mv "$partial" "$kept" || fail "couldn't name the copy $kept"
echo "==> archive kept (its dSYMs read this build's crash reports): $kept"
