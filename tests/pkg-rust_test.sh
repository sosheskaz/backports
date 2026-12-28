#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

die() { printf '%s\n' "$*" >&2; exit 1; }

# shellcheck source=scripts/lib/pkg-build-ports.sh
. scripts/lib/pkg-build-ports.sh

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
version=1.98.1
target=x86_64-unknown-freebsd
site="$root/site"
packaging="$root/packaging"
mkdir -p "$site" "$packaging/rust"
cp packaging/pkg/rust/{Makefile,pkg-descr} "$packaging/rust/"

# Rust's real key, which only signs Rust's own releases, must at least be the
# one that Rust documents.
mkdir -m 0700 "$root/gnupg"
export GNUPGHOME="$root/gnupg"
key=$(gpg --batch --with-colons --show-keys packaging/pkg/rust/signing-key.asc)
grep -Fxq 'fpr:::::::::108F66205EAEB0AAA8DD5E1C85AB96E6FA1BE5FE:' <<<"$key"

new_key() {
	gpg --batch --quiet --pinentry-mode loopback --passphrase '' \
		--quick-generate-key "$1" ed25519 sign never 2>/dev/null
}
new_key release@example.com
new_key other@example.com
gpg --batch --armor --export release@example.com >"$packaging/rust/signing-key.asc"

sign_manifest() {
	rm -f "$site/channel-rust-$version.toml.asc"
	gpg --batch --quiet --armor --local-user "$1" --detach-sign \
		"$site/channel-rust-$version.toml"
}

make_release() {
	local component hash
	for component in rustc cargo rust-std; do
		printf 'the %s archive\n' "$component" >"$site/$component-$version-$target.tar.xz"
		hash=$(shasum -a 256 "$site/$component-$version-$target.tar.xz" | cut -d' ' -f1)
		cat <<-TOML
			[pkg.$component.target.aarch64-unknown-freebsd]
			xz_url = "https://static.rust-lang.org/dist/2026-09-03/$component-$version-aarch64-unknown-freebsd.tar.xz"
			xz_hash = "$(printf '0%.0s' {1..64})"

			[pkg.$component.target.$target]
			available = true
			hash = "$(printf '1%.0s' {1..64})"
			xz_url = "https://static.rust-lang.org/dist/2026-09-03/$component-$version-$target.tar.xz"
			xz_hash = "$hash"

			[pkg.$component.target.x86_64-unknown-linux-gnu]
			xz_hash = "$(printf '2%.0s' {1..64})"

		TOML
	done >"$site/channel-rust-$version.toml"
	sign_manifest release@example.com
}

fetch_https() {
	[[ $1 == https://static.rust-lang.org/dist/* ]] || return 1
	cp "$site/${1##*/}" "$2"
}

# FreeBSD's sha256 -q interface on the other hosts that run the script suite.
sha256() {
	test "$1" = -q || return 1
	shasum -a 256 "$2" | cut -d' ' -f1
}

# Stage into a new ports tree whose lang/rust wants the given version.
stage() {
	work=$(mktemp -d "$root/work.XXXXXX")
	ports="$work/ports" cache="$work/distfiles"
	mkdir -p "$ports/lang/rust/files"
	printf 'PORTNAME=\trust\nPORTVERSION?=\t%s\nPORTREVISION?=\t4\n' "$1" >"$ports/lang/rust/Makefile"
	(stage_rust) >"$work/log" 2>&1
}

refuses() {
	local reason=$1 status=0
	stage "$version" || status=$?
	[[ $status == 1 ]] || die "expected a refusal: $reason"
	grep -Fq "$reason" "$work/log" || { cat "$work/log" >&2; die "expected: $reason"; }
}

# The version is the one that the ports tree asks for, whatever its revision.
make_release
stage "$version" || { cat "$work/log" >&2; exit 1; }
port="$ports/lang/rust"
grep -Fxq $'DISTVERSION=\t1.98.1' "$port/Makefile"
[[ ! -e $port/files && -s $port/pkg-descr ]]
[[ $(wc -l <"$port/distinfo") -eq 6 ]]
for component in rustc cargo rust-std; do
	archive="$component-$version-$target.tar.xz"
	cmp "$site/$archive" "$cache/backports-rust/$archive"
	hash=$(shasum -a 256 "$site/$archive" | cut -d' ' -f1)
	grep -Fxq "SHA256 (backports-rust/$archive) = $hash" "$port/distinfo"
done

printf 'other bytes\n' >"$site/cargo-$version-$target.tar.xz"
refuses "SHA-256 mismatch for cargo-$version-$target.tar.xz"

make_release
printf '# changed after signing\n' >>"$site/channel-rust-$version.toml"
refuses "isn't signed with Rust's key"

make_release
sign_manifest other@example.com
refuses "isn't signed with Rust's key"

make_release
sed 's/pkg.rust-std.target.x86_64-unknown-freebsd/pkg.rust-std.target.gone/' \
	"$site/channel-rust-$version.toml" >"$root/without"
mv "$root/without" "$site/channel-rust-$version.toml"
sign_manifest release@example.com
refuses "has no rust-std for FreeBSD"

# Rust is only needed if something with crates is built.
printf 'SHA256 (backports/crates/libc-0.2.0.crate) = 0\n' >"$ports/crates"
mkdir -p "$ports/sysutils/"{fd,htop}
mv "$ports/crates" "$ports/sysutils/fd/distinfo"
printf 'SHA256 (htop-3.5.3.tar.xz) = 0\n' >"$ports/sysutils/htop/distinfo"
printf '%s\n' sysutils/htop sysutils/fd >"$root/origins"
builds_rust "$root/origins"
echo sysutils/htop >"$root/origins"
! builds_rust "$root/origins" || die 'htop has no crates'

# Published packages are offered to Poudriere under their own names.
packages_all="$root/All"
published="$root/published"
mkdir -p "$packages_all" "$published/packages/golang-1.27" "$published/packages/swys"
echo toolchain >"$published/packages/golang-1.27/go127-1.27.5_2.pkg"
echo swys >"$published/packages/swys/swys-0.6.0.pkg"
seed_published "$published"
cmp "$published/packages/golang-1.27/go127-1.27.5_2.pkg" "$packages_all/go127-1.27.5_2.pkg"
cmp "$published/packages/swys/swys-0.6.0.pkg" "$packages_all/swys-0.6.0.pkg"
