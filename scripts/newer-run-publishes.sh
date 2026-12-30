#!/usr/bin/env bash
# Succeed if WORKFLOW has a run for a newer push to main that hasn't finished.
# This run may then leave publishing to it.
#
# Usage: newer-run-publishes.sh WORKFLOW_FILE
#
# pkg.yml and trixie-publish.yml ask when main changed what they publish while
# they were building it. Every run publishes all that main holds, so the latest
# one is enough, and merging again before a run is done loses nothing. It has
# to be looked up because a push can lack a run, for example with [skip ci] in
# its message. Then nobody else publishes, so this fails.
#
# main's runs take turns, so a newer one has finished only if this is an old run
# that was retried. What the newer one published isn't known here, and main may
# have changed again since, so this fails then too. An unfinished run checks
# main itself before it publishes.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/lib/common.sh
workflow=${1:?usage: newer-run-publishes.sh WORKFLOW_FILE}
: "${GITHUB_REPOSITORY:?}" "${GITHUB_RUN_NUMBER:?}"

# A re-run keeps its number, so it stays older than the runs after it. A newer
# run's own re-run doesn't count: it may be of a job after the publishing one.
latest=
newer_run() {
	local runs
	runs=$(timeout 60 gh api "repos/$GITHUB_REPOSITORY/actions/workflows/$workflow/runs?branch=main&event=push&per_page=20") || return
	latest=$(jq -r --argjson ours "$GITHUB_RUN_NUMBER" '.workflow_runs | max_by(.run_number) // empty
		| select(.run_number > $ours) | "\(.status) \(.run_attempt) \(.html_url)"' <<<"$runs") || return
	[[ -n $latest && $latest != completed\ * && $latest == *\ 1\ * ]]
}

# GitHub lists a run a little after the push that started it. Until then the
# latest one can be a run that the new one cancelled.
if retry newer_run; then
	echo "::notice::Not publishing: main has newer packages, and ${latest##* } will publish them."
elif [[ -n $latest ]]; then
	die "This run is out of date, and the newer one has finished or was retried: ${latest##* }. If that didn't publish what main holds, start $workflow on main."
else
	die "main changed what this run publishes, but no newer run of $workflow was found to publish it. Start $workflow on main."
fi
