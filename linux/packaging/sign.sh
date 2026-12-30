#!/bin/sh
# Signs the Linux release files, if there is a key to sign them with.
# Usage: packaging/sign.sh <dir with the built packages>
#
# GLINT_GPG_KEY         an ASCII-armored private key used only for Glint's Linux releases
# GLINT_GPG_PASSPHRASE  its passphrase, if it has one
#
# With no key this changes nothing. With one:
#   - every .rpm is signed, so `rpm -K` and dnf can check it;
#   - the checksum list, which covers every file, gets a detached signature. That is also how the
#     .deb files and tarballs are checked: dpkg and tar have no signature of their own that
#     installing would look at;
#   - the public key is added to the release files.
set -eu
dir=$(cd "$1" && pwd)
sums=Glint-linux-SHA256SUMS.txt
if [ -z "${GLINT_GPG_KEY:-}" ]; then
    echo "No signing key: the Linux files stay unsigned."
    exit 0
fi

GNUPGHOME=$(mktemp -d)
export GNUPGHOME
trap 'gpgconf --kill all 2>/dev/null || true; rm -rf "${GNUPGHOME:?}"' EXIT
chmod 700 "$GNUPGHOME"
printf '%s\n' "$GLINT_GPG_KEY" | gpg --batch --quiet --import
key=$(gpg --batch --list-secret-keys --with-colons | awk -F: '$1 == "fpr" { print $10; exit }')
[ -n "$key" ] || { echo "GLINT_GPG_KEY holds no private key" >&2; exit 1; }
printf '%s' "${GLINT_GPG_PASSPHRASE:-}" > "$GNUPGHOME/passphrase"
unset GLINT_GPG_KEY GLINT_GPG_PASSPHRASE

for package in "$dir"/*.rpm; do
    rpmsign --addsign \
        --define "_gpg_name $key" \
        --define "_gpg_sign_cmd_extra_args --batch --pinentry-mode loopback --passphrase-file $GNUPGHOME/passphrase" \
        "$package" > /dev/null
done
gpg --batch --armor --export "$key" > "$dir/Glint-linux-signing-key.asc"
cd "$dir"
sha256sum glint* > "$sums"
gpg --batch --yes --pinentry-mode loopback --passphrase-file "$GNUPGHOME/passphrase" \
    --local-user "$key" --armor --detach-sign --output "$sums.asc" "$sums"

# Check the result the way a user would.
gpg --batch --quiet --verify "$sums.asc" "$sums"
db=$GNUPGHOME/rpmdb
mkdir "$db"
rpmkeys --dbpath "$db" --import "$dir/Glint-linux-signing-key.asc"
for package in ./*.rpm; do
    rpmkeys --dbpath "$db" --checksig "$package" | tee "$GNUPGHOME/check"
    grep -q "signatures OK" "$GNUPGHOME/check"
done
echo "Signed with $key"
