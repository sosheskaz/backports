#!/usr/bin/env bash
# Print a port-overrides.tsv row for each package in PLAN whose version
# CHANNEL's pinned ports tree doesn't have, with the FreeBSD ports commit that
# introduced that version.
#
# Usage: GH_TOKEN=... pkg-port-pins.sh {freebsd|opnsense} PLAN_JSON [PUBLISHED]
#
# Renovate updates a version in packages/*.env, not the ports commits.
# pkg-validate.yml adds these rows to its checkout just before the build. The
# introducing commit never changes, unlike the newest one with that version, so
# main builds the port that the pull request tested, and the version in the
# signed receipt implies the commit. A row in the repository for the same
# version takes precedence.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=scripts/lib/common.sh
. scripts/lib/common.sh
# shellcheck source=scripts/lib/pkg-build-ports.sh
. scripts/lib/pkg-build-ports.sh

[[ $# == 2 || $# == 3 ]] || die 'usage: pkg-port-pins.sh {freebsd|opnsense} PLAN_JSON [PUBLISHED]'
channel=$1
plan=$2
# As for build-pkg.sh, which needs no recipe for the packages in it.
published=${3:-}
case $channel in
	freebsd) tree=freebsd/freebsd-ports@$FREEBSD_PORTS ;;
	opnsense) tree=opnsense/ports@$OPNSENSE_PORTS ;;
	*) die "unknown pkg channel '$channel'" ;;
esac

# gh prints the body of a failed answer too. Keep it from the next attempt's.
# shellcheck disable=SC2329 # retry calls it
gh_answer() {
	local answer
	answer=$(gh "$@") && printf '%s\n' "$answer"
}

# graphql REPOSITORY FIELDS prints the repository object.
graphql() {
	local answer
	# shellcheck disable=SC2016 # GraphQL variables
	answer=$(retry gh_answer api graphql -f owner="${1%/*}" -f name="${1#*/}" \
		-f query='query($owner: String!, $name: String!) { repository(owner: $owner, name: $name) { '"$2"' } }') ||
		die "could not query $1"
	jq -ce '.data.repository // error("no such repository")' <<<"$answer"
}

# port_versions REPOSITORY COMMIT:ORIGIN... prints the version that each of
# these ports has, or - if there is no such port. stage_port reads the version
# the same way.
port_versions() {
	local repository=$1 port fields='' n=0
	shift
	for port in "$@"; do
		fields+="p$((n++)): object(expression: \"$port/Makefile\") { ... on Blob { text } } "
	done
	graphql "$repository" "$fields" | jq -r --argjson n "$n" '
		. as $ports | range($n) | $ports["p\(.)"].text // ""
		| [split("\n")[] | select(test("^(DISTVERSION|PORTVERSION)=[ \t]"))][0] // ""
		| [splits("[ \t]+")][1] // "-"'
}

# introducing_commit ORIGIN VERSION
introducing_commit() {
	local page versions commit version after=null found='' newest=''
	local -a commits
	# Newest first, so the last match of the whole history is the oldest.
	while [[ -n $after ]]; do
		page=$(graphql freebsd/freebsd-ports "object(expression: \"main\") { ... on Commit {
			history(first: 100, path: \"$1\", after: $after) { pageInfo { hasNextPage endCursor } nodes { oid } } } }") ||
			return 1
		mapfile -t commits < <(jq -r '.object.history.nodes[].oid' <<<"$page")
		(("${#commits[@]}" > 0)) || break
		versions=$(port_versions freebsd/freebsd-ports "${commits[@]/%/:$1}") || return 1
		for commit in "${commits[@]}"; do
			IFS= read -r version
			newest=${newest:-$version}
			[[ $version != "$2" ]] || found=$commit
		done <<<"$versions"
		after=$(jq -r '.object.history.pageInfo | if .hasNextPage then .endCursor | tojson else "" end' <<<"$page")
	done
	[[ -n $newest ]] || { log "FreeBSD has no port $1"; return 1; }
	[[ $found =~ ^[0-9a-f]{40}$ ]] || {
		log "FreeBSD's ports don't have $1 $2. Their newest is $newest. If they are behind, run this again once they have it."
		return 1
	}
	printf '%s\n' "$found"
}

ids=() origins=() upstreams=()
wanted=$(jq -er --arg channel "$channel" '
	.channels[] | select(.id == $channel) | .packages[]
	| select((.origin | test("^[a-z0-9][a-z0-9-]*/[a-z0-9][a-z0-9-]*$")) and
		(.upstream | test("^[0-9][a-zA-Z0-9.]*$")) or error("invalid package \(.id)"))
	| [.id, .origin, .upstream, "packages/\(.id)/\(.name)-\(.version).pkg"] | @tsv' "$plan")
while IFS=$'\t' read -r id origin upstream file; do
	# It does stage the Go toolchain, which other packages build with.
	[[ -z $published || $id == golang-* || ! -s $published/$file ]] || continue
	# This repository's own recipes take their version from the manifest.
	[[ ! -d packaging/pkg/ports/$origin ]] || continue
	! awk -v channel="$channel" -v id="$id" -v version="$upstream" '
		$1 == channel && $2 == id && $3 == version {found = 1} END {exit !found}' \
		packaging/pkg/port-overrides.tsv || continue
	ids+=("$id") origins+=("$origin") upstreams+=("$upstream")
done <<<"$wanted"
(("${#ids[@]}" > 0)) || exit 0

current=$(port_versions "${tree%@*}" "${origins[@]/#/${tree#*@}:}")
status=0
n=0
while IFS= read -r version; do
	if [[ $version != "${upstreams[n]}" ]]; then
		if commit=$(introducing_commit "${origins[n]}" "${upstreams[n]}"); then
			log "${ids[n]}: $channel's ports have $version. Using FreeBSD's ${upstreams[n]} from $commit"
			printf '%s\t%s\t%s\tfreebsd/freebsd-ports\t%s\n' "$channel" "${ids[n]}" "${upstreams[n]}" "$commit"
		else
			status=1
		fi
	fi
	n=$((n + 1))
done <<<"$current"
exit "$status"
