#!/bin/zsh
# MaskShot.app をビルドして build/ に作る。
#
#   scripts/build-app.sh            # リリースビルド
#   scripts/build-app.sh --install  # ~/Applications にコピーして起動
#
# 署名：画面収録の許可が外れないよう、毎回同じ証明書で署名する。
#   SIGN_IDENTITY を指定しなければ「MaskShot Local Signing」を使う
#   （scripts/create-signing-cert.sh で作成）。見つからないときはアドホック署名にする。
#   アドホック署名だとビルドのたびに画面収録の許可を入れ直す必要がある。
set -euo pipefail

cd "${0:A:h}/.."
ROOT=$PWD
APP_NAME=MaskShot
IDENTITY=${SIGN_IDENTITY:-"MaskShot Local Signing"}
APP="$ROOT/build/$APP_NAME.app"

echo "==> swift build (release)"
swift build -c release --product "$APP_NAME" 2>&1 | grep -v "ld: warning: search path" || true
BIN_DIR=$(swift build -c release --show-bin-path)
[[ -x "$BIN_DIR/$APP_NAME" ]] || { echo "ビルドに失敗しました"; exit 1; }

echo "==> $APP を作成"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
cp "$ROOT/Support/Info.plist" "$APP/Contents/Info.plist"

echo "==> 署名"
if security find-identity -p codesigning 2>/dev/null | grep -q "\"$IDENTITY\""; then
  codesign --force --sign "$IDENTITY" --timestamp=none "$APP"
  echo "    「$IDENTITY」で署名しました"
else
  codesign --force --sign - "$APP"
  echo "    ⚠️ 証明書「$IDENTITY」が見つからないため、アドホック署名にしました。"
  echo "       ビルドのたびに画面収録の許可を入れ直すことになります。"
  echo "       scripts/create-signing-cert.sh で署名用の証明書を作れます。"
fi
codesign --verify --verbose=1 "$APP" 2>&1 | sed 's/^/    /'

if [[ "${1:-}" == "--install" ]]; then
  DEST="$HOME/Applications/$APP_NAME.app"
  echo "==> $DEST にインストール"
  pkill -x "$APP_NAME" 2>/dev/null && sleep 0.5 || true
  mkdir -p "$HOME/Applications"
  rm -rf "$DEST"
  cp -R "$APP" "$DEST"
  open "$DEST"
fi

echo "完了: $APP"
