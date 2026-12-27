#!/usr/bin/env bash
# The retry helpers in scripts/lib/common.sh: what is tried again, and what
# is reported at once.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=scripts/lib/common.sh
. scripts/lib/common.sh

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export RETRY_DELAYS='0 0'

# fails N STATUS [MESSAGE]: fail the first N calls.
fails() {
	echo call >>"$work/calls"
	(($(wc -l <"$work/calls") > $1)) && return 0
	[[ -z ${3:-} ]] || echo "$3" >&2
	return "$2"
}
# check CALLS STATUS COMMAND...
check() {
	local calls=$1 want=$2 status=0
	shift 2
	: >"$work/calls"
	"$@" 2>"$work/log" || status=$?
	[[ $status == "$want" && $(wc -l <"$work/calls") -eq $calls ]] || {
		echo "$*: status $status after $(wc -l <"$work/calls") calls, expected $want after $calls" >&2
		exit 1
	}
}

check 1 0 retry fails 0 7
check 3 0 retry fails 2 7
check 3 7 retry fails 9 7

launchpad='  File "/usr/lib/python3/dist-packages/launchpadlib/launchpad.py", line 487, in login_anonymously'
check 2 0 retry_launchpad_login fails 1 1 "$launchpad"
check 3 1 retry_launchpad_login fails 9 1 "$launchpad"
# After the login, backportpackage has unpacked the source and can't run again.
later=${launchpad/login_anonymously/_request}
check 1 1 retry_launchpad_login fails 9 1 "$later"
# A package that doesn't build is not worth building three times.
check 1 2 retry_launchpad_login fails 9 2 'dpkg-source: error: patch does not apply'
grep -Fq 'patch does not apply' "$work/log"
