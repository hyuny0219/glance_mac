#!/bin/zsh
# Usage:
#   ./build.sh            build build/Glance.app
#   ./build.sh run        build and launch
#   ./build.sh install    build, copy to ~/Applications and launch
#   ./build.sh dump       build and print one sample of every metric (no UI)
#   ./build.sh cert       once: create a local code-signing certificate (see below)
set -euo pipefail
cd "${0:A:h}"

# macOS ties permissions (Accessibility, Bluetooth, Automation, Location) to the app's
# signature. An ad-hoc signature changes on every build, so each rebuild silently loses
# them. Signing with a stable local certificate keeps them across builds.
CERT_NAME="Glance Local Signing"

if [[ "${1:-}" == cert ]]; then
  if security find-identity -p codesigning | grep -q "$CERT_NAME"; then
    echo "'$CERT_NAME' already exists"; exit 0
  fi
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  printf '%s\n' '[req]' 'distinguished_name = dn' 'x509_extensions = ext' 'prompt = no' \
    '[dn]' "CN = $CERT_NAME" \
    '[ext]' 'basicConstraints = critical,CA:false' 'keyUsage = critical,digitalSignature' \
    'extendedKeyUsage = critical,codeSigning' > "$tmp/cert.cnf"
  # System LibreSSL: Homebrew OpenSSL 3+ writes PKCS12 that `security import` rejects.
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$tmp/cert.cnf" \
    -keyout "$tmp/key.pem" -out "$tmp/cert.pem" 2>/dev/null
  pass=$(/usr/bin/openssl rand -hex 16)
  /usr/bin/openssl pkcs12 -export -inkey "$tmp/key.pem" -in "$tmp/cert.pem" -name "$CERT_NAME" \
    -out "$tmp/id.p12" -passout "pass:$pass"
  # -T: let codesign use the key without a keychain prompt on every build.
  security import "$tmp/id.p12" -k ~/Library/Keychains/login.keychain-db -P "$pass" -T /usr/bin/codesign
  echo "created '$CERT_NAME' in the login keychain (키체인 접근 앱에서 언제든 삭제 가능)"
  echo "다음 빌드부터 이 인증서로 서명합니다. 권한 목록의 Glance는 한 번 지웠다가 다시 허용하세요."
  exit 0
fi

APP=build/Glance.app
BIN="$APP/Contents/MacOS/Glance"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/Info.plist "$APP/Contents/Info.plist"

swiftc -O -swift-version 5 -parse-as-library \
  -target "$(uname -m)-apple-macos14.0" \
  -framework AppKit -framework SwiftUI -framework IOKit \
  -framework SystemConfiguration -framework CoreWLAN \
  -framework CoreLocation -framework ServiceManagement \
  -framework IOBluetooth -framework CoreAudio \
  -framework LocalAuthentication \
  Sources/*.swift -o "$BIN"

if security find-identity -p codesigning 2>/dev/null | grep -q "$CERT_NAME"; then
  codesign --force --sign "$CERT_NAME" "$APP" >/dev/null
  echo "built $APP (signed: $CERT_NAME)"
else
  codesign --force --sign - "$APP" >/dev/null
  echo "built $APP (ad-hoc: 권한이 빌드마다 초기화됨, './build.sh cert'로 해결)"
fi

case "${1:-}" in
  run)
    pkill -x Glance 2>/dev/null || true
    open "$APP"
    ;;
  install)
    pkill -x Glance 2>/dev/null || true
    mkdir -p ~/Applications
    rm -rf ~/Applications/Glance.app
    cp -R "$APP" ~/Applications/
    open ~/Applications/Glance.app
    echo "installed ~/Applications/Glance.app"
    ;;
  dump)
    "$BIN" --dump
    ;;
esac
