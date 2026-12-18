#!/bin/zsh
# ソースからビルドして ~/Applications に入れ、起動する。何度実行してもよい。
#
#   ./install.sh
#
# 1. Command Line Tools（Swift）がなければ、インストールの画面を出して終わる。入れ終わったらもう一度実行する
# 2. 署名用の証明書「MaskShot Local Signing」がなければ作る（キーチェーンのパスワードを聞かれる）
#    毎回同じ証明書で署名すると、入れ直しても「画面収録」の許可が外れない
# 3. ビルドして ~/Applications/MaskShot.app に入れ、起動する（動いている MaskShot は終了する）
set -euo pipefail
cd "${0:A:h}"

if [[ "$(uname -m)" != "arm64" ]]; then
  echo "MaskShot は Apple シリコンの Mac だけで動きます。"
  exit 1
fi

if ! xcode-select -p >/dev/null 2>&1 || ! command -v swift >/dev/null 2>&1; then
  echo "==> Command Line Tools がありません。インストールの画面を開きます。"
  xcode-select --install 2>/dev/null || true
  echo "    インストールが終わったら、もう一度 ./install.sh を実行してください。"
  exit 1
fi

echo "==> 署名用の証明書を確認"
scripts/create-signing-cert.sh

scripts/build-app.sh --install
