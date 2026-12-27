#!/usr/bin/env bash
# Examples of which commits leave the BSD packages as they were. build.yml
# skips the BSD rehearsal and pkg.yml still publishes when this says true.
set -euo pipefail
cd "$(dirname "$0")/.."

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
git ls-files -z --cached --others --exclude-standard -- scripts packages packaging .github |
	while IFS= read -r -d '' f; do if [[ -e $f ]]; then printf '%s\0' "$f"; fi; done |
	tar -cf - --null -T - | tar -xf - -C "$work"
cd "$work"
git init -q -b main
git config user.name test
git config user.email test@example.invalid
git config commit.gpgsign false
git config tag.gpgsign false
commit() { git add -A && git commit -q --allow-empty -m "$1"; }
edit() { sed "$1" "$2" >"$2.new" && ! cmp -s "$2" "$2.new" && cat "$2.new" >"$2" && rm "$2.new"; }
expect() {
	local got
	got=$(scripts/pkg-plan-matches.sh base)
	[[ $got == "$1" ]] || { echo "expected $1, got $got: $2" >&2; exit 1; }
	git reset -q --hard base
}
commit base
git tag base

echo '# note' >>scripts/ppa-published.sh
commit 'a change that only APT uses'
expect true 'an APT script does not change the BSD packages'

edit 's/^\(DEBIAN_VERSION=.*\)-[^-]*$/\1-99/' packages/fd.env
commit 'a new Debian revision'
expect true 'a Debian revision does not change the BSD version'

edit 's/^DEBIAN_VERSION=.*/DEBIAN_VERSION=99.1-1/' packages/htop.env
commit 'a new upstream version'
expect false 'an upstream version changes the package'

edit 's/^readonly FREEBSD_PORTS=[0-9a-f]*/readonly FREEBSD_PORTS=0000/' scripts/lib/pkg-build-ports.sh
commit 'another ports tree'
expect false 'the ports pin is a build input'

echo '# note' >>scripts/sign-pkg-site.sh
commit 'another way to sign the catalogs'
expect false 'an older run must not deploy over catalogs made a newer way'

edit "s/release: '[0-9.]*'/release: '99.9'/" .github/workflows/pkg-validate.yml
commit 'another FreeBSD release to build on'
expect false 'published bytes are never replaced, so an old build must not claim them'

echo '# note' >>scripts/verify-pkg-site.sh
commit 'a new client check'
expect false 'an older run did not make the new check'

# main is newer than the checkout when a finished build looks at it.
edit 's/^DEBIAN_VERSION=.*/DEBIAN_VERSION=99.1-1/' packages/htop.env
commit 'newer main'
git tag newer
git checkout -q --detach base
[[ $(scripts/pkg-plan-matches.sh newer) == false ]]

# A publishing job must not run the newer commit's code to find that out.
for script in scripts/plan-pkg.sh scripts/lib/common.sh; do
	edit "2s|^|touch '$work/.git/ran'; |" "$script"
	commit "newer $script"
	git tag -f code >/dev/null
	git checkout -q --detach base
	[[ $(scripts/pkg-plan-matches.sh code) == false ]]
	[[ ! -e .git/ran ]] || { echo "ran the newer $script" >&2; exit 1; }
done

# Without a plan on either side there is no answer, which must not read as false.
echo 'nonsense' >packages/htop.env
commit 'broken manifest'
git tag broken
git checkout -q --detach base
if scripts/pkg-plan-matches.sh broken >/dev/null 2>&1; then exit 1; fi
git checkout -q --detach broken
if scripts/pkg-plan-matches.sh base >/dev/null 2>&1; then exit 1; fi
if scripts/pkg-plan-matches.sh no-such-commit >/dev/null 2>&1; then exit 1; fi

# It leaves no worktree behind.
[[ $(git worktree list | wc -l) -eq 1 ]]
