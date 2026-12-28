#!/usr/bin/env bash
# How the BSD build finds the port of a version that Renovate updated before
# the pinned ports trees had it. A fake gh answers from files.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/bin"
# A checkout with an override and a recipe of its own, whatever the real ones are.
mkdir -p "$work/repo/scripts" "$work/repo/packaging/pkg/ports/sysutils/swys"
cp -R scripts/pkg-port-pins.sh scripts/lib "$work/repo/scripts"
echo 'freebsd fzf 0.75.0 freebsd/freebsd-ports 01b33b555a0d73b8605a5c3cd6cb96ae3f9ccb55' \
	>"$work/repo/packaging/pkg/port-overrides.tsv"
cat >"$work/bin/gh" <<'SH'
#!/usr/bin/env bash
# Ports are at $FAKE/OWNER/NAME/COMMIT/ORIGIN/Makefile, histories at
# $FAKE/history/ORIGIN, newest first.
[[ ! -e $FAKE/offline ]] || { echo 'error connecting to api.github.com' >&2; exit 1; }
for arg in "$@"; do case $arg in owner=*) owner=${arg#*=} ;; name=*) name=${arg#*=} ;; query=*) query=${arg#*=} ;; esac; done
if [[ -e $FAKE/break ]]; then
	rm "$FAKE/break"
	echo '{"data": {"repository": {}}, "errors": [{"message": "Something went wrong"}]}'
	exit 1
fi
if [[ $query =~ path:\ \"([^\"]+)\",\ after:\ (null|\"([0-9]+)\") ]]; then
	history=$FAKE/history/${BASH_REMATCH[1]}
	[[ -e $history ]] || history=/dev/null
	# Two commits to a page.
	jq -Rn --argjson from "${BASH_REMATCH[3]:-0}" '[inputs | {oid: .}] as $all
		| {nodes: $all[$from:$from + 2], pageInfo: {hasNextPage: ($all | length > $from + 2), endCursor: "\($from + 2)"}}
		| {data: {repository: {object: {history: .}}}}' "$history"
	exit
fi
grep -oE 'p[0-9]+: object\(expression: "[^"]+"' <<<"$query" | while IFS=' :"' read -r alias _ _ commit path; do
	file=$FAKE/$owner/$name/$commit/$path
	if [[ -e $file ]]; then jq -Rs --arg a "$alias" '{($a): {text: .}}' "$file"; else jq -n --arg a "$alias" '{($a): null}'; fi
done | jq -s '{data: {repository: add}}'
SH
chmod +x "$work/bin/gh"
export PATH="$work/bin:$PATH" FAKE="$work/fake" RETRY_DELAYS=0
freebsd=$(. scripts/lib/pkg-build-ports.sh; echo "$FREEBSD_PORTS")
opnsense=$(. scripts/lib/pkg-build-ports.sh; echo "$OPNSENSE_PORTS")
port() { # REPOSITORY COMMIT ORIGIN VERSION_LINE
	mkdir -p "$FAKE/$1/$2/$3"
	printf 'PORTNAME=\t%s\n%s\nPORTREVISION=\t1\nCATEGORIES=\tsysutils\n' "${3#*/}" "$4" >"$FAKE/$1/$2/$3/Makefile"
}
commit() { printf "%040d" "$1"; }
plan() { # ID ORIGIN UPSTREAM ...
	jq -n '$ARGS.positional as $a | [range(0; $a | length; 3) | {id: $a[.], origin: $a[. + 1], upstream: $a[. + 2], name: $a[.], version: $a[. + 2]}]
		| {channels: [{id: "freebsd", packages: .}, {id: "opnsense", packages: .}]}' --args "$@" >"$work/plan.json"
}
pins() { "$work/repo/scripts/pkg-port-pins.sh" "$1" "$work/plan.json" "${2:-}" >"$work/rows" 2>"$work/log"; }

# FreeBSD's tmux went 3.8, 3.8a, 3.8a with a fix, 3.9. OPNsense already has 3.8a.
mkdir -p "$FAKE/history/sysutils" "$FAKE/history/lang"
for n in 4 3 2 1; do commit "$n"; echo; done >"$FAKE/history/sysutils/tmux"
port freebsd/freebsd-ports "$(commit 1)" sysutils/tmux $'PORTVERSION=\t3.8'
port freebsd/freebsd-ports "$(commit 2)" sysutils/tmux $'PORTVERSION=\t3.8a'
port freebsd/freebsd-ports "$(commit 3)" sysutils/tmux $'PORTVERSION=\t3.8a'
port freebsd/freebsd-ports "$(commit 4)" sysutils/tmux $'PORTVERSION=\t3.9'
port freebsd/freebsd-ports "$freebsd" sysutils/tmux $'PORTVERSION=\t3.7c'
port opnsense/ports "$opnsense" sysutils/tmux $'PORTVERSION=\t3.8a'
port freebsd/freebsd-ports "$freebsd" sysutils/duf $'DISTVERSIONPREFIX=\tv\nDISTVERSION=\t0.9.1'
port opnsense/ports "$opnsense" sysutils/duf $'DISTVERSIONPREFIX=\tv\nDISTVERSION=\t0.9.1'

# The commit that introduced the version, here on the history's second page, so
# that a later fix can't change what main builds after the pull request was
# tested.
plan tmux sysutils/tmux 3.8a duf sysutils/duf 0.9.1
pins freebsd
[[ $(<"$work/rows") == $'freebsd\ttmux\t3.8a\tfreebsd/freebsd-ports\t'"$(commit 2)" ]]
pins opnsense
[[ ! -s $work/rows ]]

# A port that the pinned tree doesn't have at all, last in the plan.
commit 5 >"$FAKE/history/lang/go128"
port freebsd/freebsd-ports "$(commit 5)" lang/go128 $'DISTVERSION=\t1.28.1'
plan tmux sysutils/tmux 3.8a golang-1.28 lang/go128 1.28.1
pins opnsense
[[ $(<"$work/rows") == $'opnsense\tgolang-1.28\t1.28.1\tfreebsd/freebsd-ports\t'"$(commit 5)" ]]

# FreeBSD is behind upstream: say so, and look up the others too.
plan tmux sysutils/tmux 4.0 golang-1.28 lang/go128 1.28.1 gone sysutils/gone 1.0
if pins freebsd; then exit 1; fi
grep -Fq "don't have sysutils/tmux 4.0. Their newest is 3.9." "$work/log"
grep -Fq 'FreeBSD has no port sysutils/gone' "$work/log"
grep -Fq golang-1.28 "$work/rows"

# Nothing builds from the recipe of a published package, except that others may
# need the Go toolchain.
plan tmux sysutils/tmux 4.0 golang-1.28 lang/go128 1.28.1
mkdir -p "$work/published/packages/tmux" "$work/published/packages/golang-1.28"
echo x >"$work/published/packages/tmux/tmux-4.0.pkg"
echo x >"$work/published/packages/golang-1.28/golang-1.28-1.28.1.pkg"
pins freebsd "$work/published"
[[ $(cut -f 2 "$work/rows") == golang-1.28 ]]

# A row in the repository and a recipe of our own both take precedence.
plan fzf textproc/fzf 0.75.0 swys sysutils/swys 99.0
pins freebsd
[[ ! -s $work/rows ]]

# What a failed request printed is not part of the next answer.
plan tmux sysutils/tmux 3.8a
touch "$FAKE/break"
pins freebsd
[[ ! -e $FAKE/break && $(wc -l <"$work/rows") -eq 1 ]]

# A failed request isn't mistaken for a port that doesn't exist.
touch "$FAKE/offline"
plan tmux sysutils/tmux 3.8a
if pins freebsd; then exit 1; fi
grep -Fq 'could not query freebsd/freebsd-ports' "$work/log"
if grep -Fq 'no port' "$work/log"; then exit 1; fi
[[ ! -s $work/rows ]]
