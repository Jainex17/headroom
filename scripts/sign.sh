#!/bin/sh
# Signs dist/Headroom.app with a certificate that exists only on this Mac.
# macOS ties Full Disk Access to the signature. Without a fixed one, every new build loses the permission.
set -e
umask 077
app=$1
folder="$HOME/Library/Application Support/Headroom/signing"
chain="$folder/headroom.keychain-db"
name="Headroom local signing"

if [ ! -f "$chain" ]; then
  mkdir -p "$folder"
  openssl=/usr/bin/openssl
  $openssl rand -hex 24 > "$folder/password"
  password=$(cat "$folder/password")
  cat > "$folder/request" <<R
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=$name
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
R
  $openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$folder/request" -keyout "$folder/key.pem" -out "$folder/cert.pem" 2> /dev/null
  $openssl pkcs12 -export -inkey "$folder/key.pem" -in "$folder/cert.pem" -name "$name" -out "$folder/id.p12" -passout "pass:$password"
  security create-keychain -p "$password" "$chain"
  security set-keychain-settings "$chain"
  security import "$folder/id.p12" -k "$chain" -P "$password" -T /usr/bin/codesign > /dev/null
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$chain" > /dev/null
  rm -f "$folder/key.pem" "$folder/id.p12" "$folder/request"
fi

security unlock-keychain -p "$(cat "$folder/password")" "$chain"
hash=$(/usr/bin/openssl x509 -in "$folder/cert.pem" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g')

# codesign only looks in the user's keychain list, so add this one for a moment.
before=$(security list-keychains -d user | sed 's/^ *"//; s/"$//')
restore() { (IFS='
'; set -f; security list-keychains -d user -s $before); }
trap restore EXIT
trap 'exit 1' INT TERM
(IFS='
'; set -f; security list-keychains -d user -s $before "$chain")

codesign --force --sign "$hash" --identifier app.headroom.mac.panel "$app/Contents/MacOS/HeadroomPanel"
codesign --force --sign "$hash" --identifier app.headroom.mac.clip "$app/Contents/MacOS/HeadroomClip"
codesign --force --sign "$hash" "$app"
codesign --verify --strict "$app"
