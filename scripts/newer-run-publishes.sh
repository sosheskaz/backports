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

# A re-run keeps its number, so it stays older than the runs after it.
latest_run() {
	local runs
	runs=$(timeout 60 gh api "repos/$GITHUB_REPOSITORY/actions/workflows/$workflow/runs?branch=main&event=push&per_page=20") || return
	latest=$(jq -er --argjson ours "$GITHUB_RUN_NUMBER" '.workflow_runs | max_by(.run_number)
		| select(.run_number > $ours) | "\(.status) \(.conclusion) \(.html_url)"' <<<"$runs")
}

# GitHub lists a run a little after the push that started it.
latest=
retry latest_run || die "main changed what this run publishes, but no newer run of $workflow was found to publish it. Start $workflow on main."
read -r status conclusion url <<<"$latest"
[[ $status != completed ]] ||
	die "This run is out of date, and a newer one has finished ($conclusion): $url. If that didn't publish what main holds, start $workflow on main."
echo "::notice::Not publishing: main has newer packages, and $url will publish them."
