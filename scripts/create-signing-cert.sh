#!/bin/zsh
# ローカル署名用の自己署名証明書「MaskShot Local Signing」を作り、ログインキーチェーンに入れる。
#
# 毎回同じ証明書で署名すると、ビルドし直しても「画面収録」の許可が外れない。
# Apple Developer の証明書を持っている場合は、これを使わずに
#   SIGN_IDENTITY="Apple Development: ..." scripts/build-app.sh
# としてもよい。
#
# 途中で、キーチェーンへの読み込みと証明書の信頼設定のためにパスワードを聞かれる。
set -euo pipefail

NAME="MaskShot Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -p codesigning 2>/dev/null | grep -q "\"$NAME\""; then
  echo "証明書「$NAME」はすでにあります。"
  exit 0
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/cert.cnf" <<CNF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no
[ dn ]
CN = $NAME
[ ext ]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CNF

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -config "$WORK/cert.cnf" >/dev/null 2>&1

PASS=$(openssl rand -hex 16)
openssl pkcs12 -export -legacy -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
  -name "$NAME" -out "$WORK/cert.p12" -passout "pass:$PASS" 2>/dev/null \
  || openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
       -name "$NAME" -out "$WORK/cert.p12" -passout "pass:$PASS"

security import "$WORK/cert.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign
# コード署名用として信頼する（パスワードを聞かれる）
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$WORK/cert.pem"

echo "証明書「$NAME」を作成しました。scripts/build-app.sh で使われます。"
