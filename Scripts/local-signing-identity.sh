#!/usr/bin/env bash
#
# Creates (once) and unlocks a self-signed code-signing identity for local builds.
# Signing with a stable certificate keeps macOS privacy permissions across rebuilds,
# and unlike an identifier-only ad-hoc requirement it cannot be satisfied by another
# program that merely claims the same bundle identifier.
#
# Prints two lines: the keychain path and the identity's SHA-1 hash.

set -euo pipefail

IDENTITY_NAME="Pomodoro Local Development"
KEYCHAIN_PATH="$HOME/Library/Keychains/pomodoro-local-signing.keychain-db"
PASSWORD_SERVICE="com.shadkhan.Pomodoro.local-signing"
ACCOUNT="${USER:-$(id -un)}"
OPENSSL=/usr/bin/openssl

identity_hash() {
    security find-identity -p codesigning "$KEYCHAIN_PATH" 2>/dev/null \
        | awk -v name="\"$IDENTITY_NAME\"" 'index($0, name) { print $2; exit }'
}

# The keychain is locked after every logout, so it must stay off the search list;
# otherwise other apps could trigger unlock prompts for it.
remove_from_search_list() {
    local keychains=()
    local entry

    while IFS= read -r entry; do
        entry="${entry#"${entry%%[![:space:]]*}"}"
        entry="${entry#\"}"
        entry="${entry%\"}"

        if [[ -n "$entry" && "$entry" != *"/$(basename "$KEYCHAIN_PATH")" ]]; then
            keychains+=("$entry")
        fi
    done < <(security list-keychains -d user)

    if (( ${#keychains[@]} > 0 )); then
        security list-keychains -d user -s "${keychains[@]}"
    fi
}

if [[ -f "$KEYCHAIN_PATH" ]] \
    && password="$(security find-generic-password -a "$ACCOUNT" -s "$PASSWORD_SERVICE" -w 2>/dev/null)" \
    && security unlock-keychain -p "$password" "$KEYCHAIN_PATH" 2>/dev/null; then
    hash="$(identity_hash)"

    if [[ -n "$hash" ]]; then
        printf '%s\n%s\n' "$KEYCHAIN_PATH" "$hash"
        exit 0
    fi
fi

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

if [[ -f "$KEYCHAIN_PATH" ]]; then
    security delete-keychain "$KEYCHAIN_PATH" 2>/dev/null || rm -f "$KEYCHAIN_PATH"
fi

password="$("$OPENSSL" rand -hex 32)"
security add-generic-password -U \
    -a "$ACCOUNT" \
    -s "$PASSWORD_SERVICE" \
    -l "Pomodoro local signing keychain" \
    -w "$password"
security create-keychain -p "$password" "$KEYCHAIN_PATH"
remove_from_search_list
security set-keychain-settings "$KEYCHAIN_PATH"
security unlock-keychain -p "$password" "$KEYCHAIN_PATH"

cat > "$WORK_DIR/certificate.cnf" <<EOF
[ req ]
distinguished_name = subject
x509_extensions = extensions
prompt = no

[ subject ]
CN = $IDENTITY_NAME

[ extensions ]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF

"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -sha256 -days 3650 \
    -config "$WORK_DIR/certificate.cnf" \
    -keyout "$WORK_DIR/key.pem" \
    -out "$WORK_DIR/certificate.pem" 2>/dev/null

P12_PASSWORD="$("$OPENSSL" rand -hex 16)"
"$OPENSSL" pkcs12 -export \
    -name "$IDENTITY_NAME" \
    -inkey "$WORK_DIR/key.pem" \
    -in "$WORK_DIR/certificate.pem" \
    -out "$WORK_DIR/identity.p12" \
    -passout "pass:$P12_PASSWORD"

security import "$WORK_DIR/identity.p12" \
    -k "$KEYCHAIN_PATH" \
    -P "$P12_PASSWORD" \
    -T /usr/bin/codesign >/dev/null
security set-key-partition-list \
    -S apple-tool:,apple:,codesign: \
    -s \
    -k "$password" \
    "$KEYCHAIN_PATH" >/dev/null

hash="$(identity_hash)"

if [[ -z "$hash" ]]; then
    printf 'Could not create the local signing identity.\n' >&2
    exit 1
fi

printf '%s\n%s\n' "$KEYCHAIN_PATH" "$hash"
