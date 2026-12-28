#!/usr/bin/env bash
# How a build finds a Debian source version that the suite no longer has. A
# fake curl answers as snapshot.debian.org does.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/bin"
cat >"$work/bin/curl" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "${!#}" >>"$FAKE_URLS"
while (($#)); do case $1 in --output) exec >"$2" ;; esac; shift; done
[[ -s $FAKE_ANSWER ]] || exit 22
if [[ -e $FAKE_BREAK ]]; then
	rm "$FAKE_BREAK"
	head -c 20 "$FAKE_ANSWER"
	exit 18
fi
cat "$FAKE_ANSWER"
SH
chmod +x "$work/bin/curl"
export PATH="$work/bin:$PATH" FAKE_URLS="$work/urls" FAKE_ANSWER="$work/answer" FAKE_BREAK="$work/break" RETRY_DELAYS=0
seen() { (. scripts/lib/common.sh; debian_first_seen "$@") 2>"$work/log"; }

# The .dsc is new in each version. The upstream tarball came with an older one.
cat >"$work/answer" <<'JSON'
{"fileinfo": {
  "aa": [{"name": "tmux_3.8.orig.tar.gz", "archive_name": "debian", "first_seen": "20260901T000000Z"}],
  "bb": [{"name": "tmux_3.8-2.dsc", "archive_name": "debian-security", "first_seen": "20260930T000000Z"},
         {"name": "tmux_3.8-2.dsc", "archive_name": "debian", "first_seen": "20261009T145124Z"}]}}
JSON
[[ $(seen tmux 3.8-2) == 20261009T145124Z ]]
grep -Fxq 'https://snapshot.debian.org/mr/package/tmux/3.8-2/srcfiles?fileinfo=1' "$work/urls"

# What came before a broken connection is not part of the next answer.
touch "$work/break"
[[ $(seen tmux 3.8-2) == 20261009T145124Z ]]
[[ ! -e $work/break ]]

# An epoch is part of the version there.
seen tmux 1:3.8-2 >/dev/null
grep -Fxq 'https://snapshot.debian.org/mr/package/tmux/1%3A3.8-2/srcfiles?fileinfo=1' "$work/urls"

# Never a guess: the timestamp becomes part of an archive URL.
for answer in '{"fileinfo": {}}' '{}' 'busy' \
	'{"fileinfo": {"bb": [{"name": "a.dsc", "archive_name": "debian", "first_seen": "../../evil"}]}}'; do
	printf '%s\n' "$answer" >"$work/answer"
	if seen tmux 3.8-2; then echo "accepted: $answer" >&2; exit 1; fi
	grep -Fq 'does not know when Debian got tmux 3.8-2' "$work/log"
done

# A failed request is retried, then reported as such.
: >"$work/answer"
: >"$work/urls"
if seen tmux 3.8-2; then exit 1; fi
[[ $(wc -l <"$work/urls") -eq 2 ]]
grep -Fq 'could not look up' "$work/log"
