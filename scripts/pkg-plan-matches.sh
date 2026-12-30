#!/usr/bin/env bash
# Print true if COMMIT plans the same BSD packages as this checkout and builds,
# checks and publishes them the same way, else false.
#
# Usage: pkg-plan-matches.sh COMMIT
#
# plan-pkg.sh's plan holds each package's version and a digest of its build
# inputs, so equal plans mean equal packages, whatever else changed between
# the commits. The plan leaves out the workflows, such as the FreeBSD release
# they build on, and the scripts that check and publish the packages, so those
# files are compared themselves. build.yml uses this to skip the BSD rehearsal,
# and pkg.yml to tell whether a newer main commit supersedes the packages it
# just built.
# Fails if either has no valid plan: false would tell pkg.yml that a newer run
# has to publish, when the truth is unknown.
set -euo pipefail
cd "$(dirname "$0")/.."
commit=$(git rev-parse --verify --quiet "${1:?usage: pkg-plan-matches.sh COMMIT}^{commit}") || {
	echo "error: $1 is not a commit here" >&2
	exit 1
}

ours=$(scripts/plan-pkg.sh)
# As in pkg.yml's path filter, which must cover all of these: false means that
# the push to main that changed them started a run of its own.
pipeline=(
	.github/workflows/pkg.yml .github/workflows/pkg-client.yml .github/workflows/pkg-validate.yml
	'scripts/*-pkg.sh' 'scripts/*-pkg-*.sh' 'scripts/pkg-*' scripts/publish-pkg.py
	scripts/newer-run-publishes.sh
	tests/pkg-native-examples.sh # verify-pkg-site.sh runs it
	scripts/lib/common.sh        # plan-pkg.sh sources it
)
status=0
git diff --quiet "$commit" -- "${pipeline[@]}" || status=$?
((status <= 1)) || exit "$status"
if ((status == 1)); then
	echo false
	exit
fi

# Only now is their plan-pkg.sh known to be ours. pkg.yml calls this from its
# publishing jobs, which must not run code that this run did not validate.
work=$(mktemp -d)
trap 'git worktree remove --force "$work/tree" >/dev/null 2>&1 || true; rm -rf -- "$work"' EXIT
git worktree add --quiet --detach "$work/tree" "$commit"
theirs=$("$work/tree/scripts/plan-pkg.sh")
if [[ $theirs == "$ours" ]]; then
	echo true
else
	echo false
fi
