#!/bin/zsh
# リリースビルドして build/Najimacs.app を組み立てる。
set -euo pipefail

cd "$(dirname "$0")/.."
# SwiftTerm の Metal シェーダーのために Metal Toolchain を要求されないよう、native を指定する（Package.swift 参照）
swift build -c release --build-system native

# 書類フォルダが iCloud Drive と同期していると、組み立て中のアプリに iCloud が Finder 情報を付け、
# codesign が「resource fork, Finder information, or similar detritus not allowed」で失敗する。
# iCloud の外の一時フォルダで組み立てて署名し、できあがったものを build/ に移す。
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/Najimacs.app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --build-system native --show-bin-path)/Najimacs" "$app/Contents/MacOS/Najimacs"
cp Resources/Info.plist "$app/Contents/Info.plist"
mkdir -p "$app/Contents/Resources"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp LICENSE THIRD-PARTY-LICENSES.txt "$app/Contents/Resources/"
xattr -cr "$app"

# Apple Intelligenceの作文ツールは、チームIDのある署名でないと結果を返さない（ad-hoc署名だと
# 校正などを選んでも何も起きない）。開発用の証明書があればそれで署名し、なければad-hoc署名にする。
# 使う証明書は NAJIMACS_SIGN_IDENTITY で指定できる。
identity="${NAJIMACS_SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
  identity=$(security find-identity -v -p codesigning 2>/dev/null |
    awk -F'"' '/"(Apple Development|Developer ID Application):/ { print $2; exit }')
fi
if [[ -n "$identity" ]]; then
  codesign --force --sign "$identity" "$app"
else
  echo "警告: 開発用の証明書がないのでad-hoc署名にします。作文ツールの校正などは動きません。" >&2
  codesign --force --sign - "$app"
fi

mkdir -p build
rm -rf build/Najimacs.app
ditto "$app" build/Najimacs.app
codesign --verify --strict build/Najimacs.app

echo "$PWD/build/Najimacs.app"
