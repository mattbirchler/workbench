#!/bin/zsh
# Points the Homebrew cask at a Workbench release, so
#
#   brew install --cask mattbirchler/tap/workbench
#
# installs the newest version. The cask lives in Casks/workbench.rb on
# mattbirchler/homebrew-tap, next to the command line tools' formulas.
#
#   scripts/update-homebrew.sh                      the latest GitHub release
#   scripts/update-homebrew.sh 0.11.4 76 [zip]      a given one
#
# publish.sh runs it after each release, passing the zip it just uploaded.
# Without a zip, it downloads the release's zip to take its checksum.
# `make homebrew` runs it by hand, say if that step failed.
#
# Copies installed through Homebrew update themselves through Sparkle, like
# any other copy (the cask says auto_updates), so the cask only decides
# what a new install gets.
#
# DRY_RUN=1 writes the cask to build/homebrew/ without committing or pushing.
set -euo pipefail
cd "$(dirname "$0")/.."

TAP_REPO=mattbirchler/homebrew-tap
RELEASES_REPO=mattbirchler/workbench
WORK=build/homebrew
DRY_RUN=${DRY_RUN:-0}

fail() { echo "$1" >&2; exit 1; }

VERSION=${1:-}
BUILD=${2:-}
ZIP=${3:-}

rm -rf "$WORK" && mkdir -p "$WORK"

if [[ -z "$VERSION" ]]; then
    # Tags look like v0.11.4-76.
    TAG=$(gh release view --repo "$RELEASES_REPO" --json tagName -q .tagName) || fail "Couldn't find the latest release."
    [[ "$TAG" =~ '^v([0-9.]+)-([0-9]+)$' ]] || fail "The latest release's tag, $TAG, isn't v<version>-<build>."
    VERSION=${match[1]}
    BUILD=${match[2]}
fi
[[ -n "$BUILD" ]] || fail "Usage: scripts/update-homebrew.sh [<version> <build> [zip]]"
TAG="v$VERSION-$BUILD"
ZIP_NAME="Workbench-$VERSION-$BUILD.zip"

if [[ -z "$ZIP" ]]; then
    gh release download "$TAG" --repo "$RELEASES_REPO" --pattern "$ZIP_NAME" --dir "$WORK" \
        || fail "Couldn't download $ZIP_NAME from the $TAG release."
    ZIP="$WORK/$ZIP_NAME"
fi
[[ -f "$ZIP" ]] || fail "No zip at $ZIP."
SHA=$(shasum -a 256 "$ZIP" | cut -d' ' -f1)

gh repo clone "$TAP_REPO" "$WORK/tap" -- -q
mkdir -p "$WORK/tap/Casks"
CASK="$WORK/tap/Casks/workbench.rb"

# Homebrew's own list has an unrelated cask called workbench, so this one
# is always installed by its full name, mattbirchler/tap/workbench.
cat > "$CASK" <<EOF
cask "workbench" do
  version "$VERSION,$BUILD"
  sha256 "$SHA"

  url "https://github.com/$RELEASES_REPO/releases/download/v#{version.csv.first}-#{version.csv.second}/Workbench-#{version.csv.first}-#{version.csv.second}.zip"
  name "Workbench"
  desc "Run Claude Code and Codex across all your projects"
  homepage "https://workbenchapp.dev/"

  # The same feed Sparkle reads.
  livecheck do
    url "https://workbenchapp.dev/appcast.xml"
    strategy :sparkle
  end

  # Sparkle keeps installed copies up to date, so brew leaves them alone.
  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :tahoe

  app "Workbench.app"

  zap trash: [
    "~/Library/Application Support/Bench",
    "~/Library/Caches/me.birchtree.Bench",
    "~/Library/HTTPStorages/me.birchtree.Bench",
    "~/Library/HTTPStorages/me.birchtree.Bench.binarycookies",
    "~/Library/Preferences/me.birchtree.Bench.plist",
  ]
end
EOF

if [[ "$DRY_RUN" == 1 ]]; then
    cp "$CASK" "$WORK/workbench.rb"
    echo "Dry run done. Cask: $WORK/workbench.rb"
    exit 0
fi

if [[ -z "$(git -C "$WORK/tap" status --porcelain)" ]]; then
    echo "The Homebrew cask already points at Workbench $VERSION build $BUILD."
    exit 0
fi
git -C "$WORK/tap" add Casks/workbench.rb
git -C "$WORK/tap" commit -q -m "workbench $VERSION build $BUILD"
git -C "$WORK/tap" push -q origin HEAD
echo "Homebrew now installs Workbench $VERSION build $BUILD."
