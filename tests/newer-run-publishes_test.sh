#!/usr/bin/env bash
# When a run that main has overtaken may leave publishing to a newer run. A
# fake gh answers from a file.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/bin"
cat >"$work/bin/gh" <<'GH'
#!/usr/bin/env bash
[[ $* == 'api repos/example/archive/actions/workflows/pkg.yml/runs?branch=main&event=push&per_page=20' ]] ||
	{ echo "unexpected: gh $*" >&2; exit 2; }
# The first answers can differ, as when GitHub hasn't listed a run yet.
if [[ -s $FAKE.first ]]; then cat "$FAKE.first"; rm "$FAKE.first"; exit; fi
[[ -e $FAKE ]] || { echo 'error connecting to api.github.com' >&2; exit 1; }
cat "$FAKE"
GH
chmod +x "$work/bin/gh"
export PATH="$work/bin:$PATH" FAKE="$work/runs" RETRY_DELAYS='0 0'
export GITHUB_REPOSITORY=example/archive GITHUB_RUN_NUMBER=5
runs() { # NUMBER STATUS CONCLUSION ...
	jq -n '$ARGS.positional as $a | {workflow_runs: [range(0; $a | length; 3) | {
		run_number: ($a[.] | tonumber), status: $a[. + 1],
		conclusion: (if $a[. + 2] == "-" then null else $a[. + 2] end), run_attempt: ($ENV.ATTEMPT // "1" | tonumber), html_url: "https://example.invalid/\($a[.])"}]}' --args "$@"
}
publishes() { scripts/newer-run-publishes.sh pkg.yml >"$work/out" 2>&1; }
yes() { publishes || { echo "expected a newer run: $1" >&2; cat "$work/out" >&2; exit 1; }; grep -qF "$2" "$work/out"; }
no() { if publishes; then echo "expected no newer run: $1" >&2; exit 1; fi; grep -qF "$2" "$work/out"; }

# Merged again while this run was building: the next one waits for it to end.
runs 6 pending - 5 in_progress - 4 completed success >"$FAKE"
yes 'it is waiting for this one' https://example.invalid/6

# A third merge replaces the waiting run, and publishes for all three.
runs 7 pending - 6 completed cancelled 5 in_progress - >"$FAKE"
yes 'the latest run publishes for the cancelled one too' https://example.invalid/7

# Passing here would leave main's packages unpublished without a failed run.
runs 5 in_progress - 4 completed success >"$FAKE"
no 'the newer push started no run' 'no newer run of pkg.yml'
echo '{"workflow_runs": []}' >"$FAKE"
no 'no runs at all' 'no newer run of pkg.yml'

# An old run that is retried can't tell whether the newer one published what
# main holds now: main may have changed again without starting a run.
for conclusion in success failure cancelled; do
	runs 5 in_progress - 6 completed "$conclusion" >"$FAKE"
	no "the newer run is over ($conclusion)" 'finished or was retried: https://example.invalid/6'
done
runs 7 completed cancelled 6 in_progress - 5 in_progress - >"$FAKE"
no 'only the latest run is for what main holds now' 'finished or was retried: https://example.invalid/7'
ATTEMPT=2 runs 6 in_progress - 5 in_progress - >"$FAKE"
no 'the retry may be of a job after the publishing one' 'finished or was retried: https://example.invalid/6'

# GitHub can take a moment to list a run, or fail to answer.
runs 5 in_progress - >"$FAKE.first"
runs 6 queued - 5 in_progress - >"$FAKE"
yes 'the run was listed late' https://example.invalid/6
runs 6 completed cancelled 5 in_progress - >"$FAKE.first"
runs 7 pending - 6 completed cancelled 5 in_progress - >"$FAKE"
yes 'the run it was cancelled for was listed late' https://example.invalid/7
rm "$FAKE"
no 'GitHub does not answer' 'no newer run of pkg.yml'
