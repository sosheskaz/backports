#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/bin"
export PATH="$work/bin:$PATH"
export BUILDER_TEST_CALLS="$work/calls"
unset APT_CACHE_DIR

# Keep the fixture on the Ubuntu build path on every test host.
cat > "$work/bin/sed" <<'SH'
#!/usr/bin/env bash
[[ $* == '-n s/^VERSION_CODENAME=//p /etc/os-release' ]]
echo resolute
SH
cat > "$work/bin/sudo" <<'SH'
#!/usr/bin/env bash
exec "$@"
SH
# The APT configuration must not reach the test host.
cat > "$work/bin/tee" <<'SH'
#!/usr/bin/env bash
[[ $* == /etc/apt/apt.conf.d/80-ci-retries ]]
cat > "$BUILDER_TEST_CALLS.conf"
SH
cat > "$work/bin/sleep" <<'SH'
#!/usr/bin/env bash
exit 0
SH
cat > "$work/bin/apt-get" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$BUILDER_TEST_CALLS"
[[ $1 == update ]] || exit 0
if [[ $BUILDER_TEST_FAILURE == signature ]]; then
	echo 'E: The repository is not signed.' >&2
	exit 100
fi
# As apt-get does: unreachable archives are an error only when asked to be.
if [[ $BUILDER_TEST_FAILURE == unreachable && $* != *No-Cache* ]]; then
	echo 'Some index files failed to download. They have been ignored, or old ones used instead.' >&2
	[[ $* != *--error-on=any* ]] || exit 100
	exit 0
fi
[[ $BUILDER_TEST_FAILURE != unreachable ]] || exit 0
if [[ $BUILDER_TEST_FAILURE == persistent || $* != *No-Cache* ]]; then
	echo 'File has unexpected size (1272697 != 1272717). Mirror sync in progress?' >&2
	exit 100
fi
SH
chmod +x "$work/bin/"*

for failure in transient unreachable; do
	: > "$BUILDER_TEST_CALLS"
	BUILDER_TEST_FAILURE="$failure" scripts/setup-builder.sh build > "$work/log" 2>&1 || {
		cat "$work/log" >&2
		exit 1
	}
	[[ $(grep -c '^update' "$BUILDER_TEST_CALLS") == 2 ]]
	grep -Fxq 'update --error-on=any -o Acquire::http::No-Cache=true' "$BUILDER_TEST_CALLS"
	grep -q '^install ' "$BUILDER_TEST_CALLS"
	grep -Fxq 'Acquire::Retries "6";' "$BUILDER_TEST_CALLS.conf"
done

for failure in persistent signature; do
	: > "$BUILDER_TEST_CALLS"
	status=0
	BUILDER_TEST_FAILURE="$failure" scripts/setup-builder.sh build > "$work/log" 2>&1 || status=$?
	[[ $status == 100 ]]
	if grep -q '^install ' "$BUILDER_TEST_CALLS"; then
		cat "$BUILDER_TEST_CALLS" >&2
		exit 1
	fi
	if [[ $failure == persistent ]]; then
		[[ $(grep -c '^update' "$BUILDER_TEST_CALLS") == 4 ]]
		grep -Fq 'Mirror sync in progress?' "$work/log"
	else
		[[ $(wc -l < "$BUILDER_TEST_CALLS") -eq 1 ]]
		grep -Fq 'The repository is not signed.' "$work/log"
	fi
done
