#!/usr/bin/env bash
# Pull the latest Claude Code tree of pstack from cursor/plugins into the `upstream` branch.
# Run from anywhere inside this repo. It never touches `main`; merge yourself afterwards,
# or pass --pr to push `upstream` and open a PR that merges it into `main` (what the scheduled workflow runs).
# shellcheck disable=SC2016 # backticks in printf formats are Markdown code spans
set -euo pipefail

case "${1-}" in
  '') PR= ;;
  --pr) PR=1 ;;
  *) echo "usage: $0 [--pr]" >&2; exit 2 ;;
esac

REPO=${UPSTREAM_REPO:-https://github.com/cursor/plugins.git}
WEB=https://github.com/cursor/plugins
TREE=harness/pstack/claude-code

cd "$(git rev-parse --show-toplevel)"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# Explicit refspecs: actions/checkout may leave remote.origin.fetch unset.
git fetch -q origin +refs/heads/main:refs/remotes/origin/main +refs/heads/upstream:refs/remotes/origin/upstream
if ! git rev-parse -q --verify refs/heads/upstream >/dev/null ||
   git merge-base --is-ancestor upstream origin/upstream; then
  git update-ref refs/heads/upstream origin/upstream
elif ! git merge-base --is-ancestor origin/upstream upstream; then
  echo "local upstream has diverged from origin/upstream; reconcile it first." >&2
  exit 1
fi
BASE=$(git rev-parse upstream)
OLD=$(git cat-file -p upstream:UPSTREAM_COMMIT)

# No --depth: the report walks OLD..SHA. The sparse checkout is what fetches the tree's blobs.
git clone -q --filter=blob:none --sparse "$REPO" "$TMP/src"
git -C "$TMP/src" sparse-checkout set "$TREE"
SHA=$(git -C "$TMP/src" rev-parse HEAD)
SRC=$(git -C "$TMP/src" rev-parse "HEAD:$TREE")

if [ "$(git -C "$TMP/src" rev-parse "$OLD:$TREE")" = "$SRC" ]; then
  if [ -z "$PR" ]; then
    echo "$TREE unchanged since cursor/plugins@${OLD:0:7} (head is ${SHA:0:7}); nothing to do."
    exit 0
  fi
  echo "$TREE unchanged since cursor/plugins@${OLD:0:7} (head is ${SHA:0:7}); upstream is up to date."
else
  # Copy objects, not files: with core.filemode=false, git add gives every new file mode 100644 and drops its exec bit.
  git -C "$TMP/src" rev-list --objects "$SRC" | cut -d' ' -f1 |
    git -C "$TMP/src" pack-objects -q --stdout | git unpack-objects -q
  STAMP=$(printf '%s\n' "$SHA" | git hash-object -w --stdin)

  export GIT_INDEX_FILE="$TMP/index"
  git read-tree "$SRC"
  git update-index --force-remove README.md
  git update-index --add --cacheinfo "100644,$(git rev-parse "$SRC:README.md"),README.upstream.md"
  git update-index --add --cacheinfo "100644,$STAMP,UPSTREAM_COMMIT"
  NEW=$(git commit-tree "$(git write-tree)" -p "$BASE" -m "upstream: cursor/plugins@${SHA:0:7} $TREE")
  unset GIT_INDEX_FILE

  # Computed before the ref moves: the diff can hit the network, and a rerun would print nothing.
  LOG=$(git -C "$TMP/src" log --format='- %h %ad %s' --date=short "$OLD..$SHA" -- "$TREE")
  STAT=$(git -C "$TMP/src" diff --shortstat "$OLD" "$SHA" -- "$TREE")
  git update-ref refs/heads/upstream "$NEW" "$BASE"

  echo "upstream updated to cursor/plugins@${SHA:0:7} (was ${OLD:0:7})."
  echo "$WEB/compare/$OLD...$SHA"
  echo "$LOG"
  echo "$STAT"
fi

if [ -z "$PR" ]; then
  echo "next: merge upstream into main, add an entry to UPSTREAM_LOG.md, then git push origin main upstream"
  exit 0
fi

# --pr: every step below reads the current state of origin, so a rerun finishes what a failed run started.
git push origin refs/heads/upstream:refs/heads/upstream

MAIN=$(git rev-parse origin/main)
UP=$(git rev-parse upstream)
FROM=$(git cat-file -p "$MAIN:UPSTREAM_COMMIT")
TO=$(git cat-file -p "$UP:UPSTREAM_COMMIT")
if [ "$FROM" = "$TO" ]; then
  echo "main already has cursor/plugins@${TO:0:7}."
  exit 0
fi

BRANCH=sync/upstream-${TO:0:7}
EXISTING=$(gh pr list --head "$BRANCH" --state all --json url,state --jq '.[0] | select(.) | "\(.state) \(.url)"')
if [ -n "$EXISTING" ]; then
  echo "$BRANCH already has a PR: $EXISTING"
  exit 0
fi

version() { git cat-file -p "$1:plugin.json" | awk -F'"' '$2 == "version" && !n++ { print $4 }'; }
setver() { awk -v v="$1" '!n && /"version":/ { sub(/"version": *"[^"]*"/, "\"version\": \"" v "\""); n = 1 } 1'; }
ticks() { awk '{ printf "%s`%s`", (NR > 1 ? "、" : ""), $0 }'; }

MB=$(git merge-base "$MAIN" "$UP")
UPVER=$(version "$UP")
MAINVER=$(version "$MAIN")
MBVER=$(version "$MB")
case $MAINVER in
  "$UPVER"-k.*) VERSION=$UPVER-k.$((${MAINVER##*-k.} + 1)) ;;
  *) VERSION=$UPVER-k.1 ;;
esac

MERGE=$(git merge-tree --write-tree --name-only --no-messages "$MAIN" "$UP") || [ $? -eq 1 ]
CONFLICTS=$(printf '%s\n' "$MERGE" | sed 1d)
MANUAL=$(printf '%s\n' "$CONFLICTS" | sed -e '/^plugin\.json$/d' -e '/^\.claude-plugin\/plugin\.json$/d' -e '/^$/d')
AUTO=
HAND=

export GIT_INDEX_FILE="$TMP/merge-index"
git read-tree "${MERGE%%$'\n'*}"
# A version file that main changed only in its version line takes upstream's copy with the new version.
for f in plugin.json .claude-plugin/plugin.json; do
  if [ "$(git cat-file -p "$MAIN:$f" | setver -)" = "$(git cat-file -p "$MB:$f" | setver -)" ]; then
    git update-index --cacheinfo "100644,$(git cat-file -p "$UP:$f" | setver "$VERSION" | git hash-object -w --stdin),$f"
    if grep -xF "$f" <<<"$CONFLICTS" >/dev/null; then AUTO=$(printf '%s\n' "$AUTO" "$f" | sed '/^$/d'); fi
  else
    HAND=$(printf '%s\n' "$HAND" "$f" | sed '/^$/d')
    MANUAL=$(printf '%s\n' "$MANUAL" "$f" | sed '/^$/d')
  fi
done

git -C "$TMP/src" log --format="- [%h]($WEB/commit/%H) %s" "$FROM..$TO" -- "$TREE" >"$TMP/commits.md"
COUNT=$(awk 'END { print NR }' "$TMP/commits.md")
PRS=$(sed -n 's/.*(#\([0-9][0-9]*\))$/\1/p' "$TMP/commits.md" | sort -n -u | sed 's/^/#/' | paste -s -d , - | sed 's/,/, /g')
SIZE=$(git diff --numstat "$MB" "$UP" -- . ':(exclude)UPSTREAM_COMMIT' |
  awk '{ f++; a += $1; d += $2 } END { printf "%dファイル (+%d / -%d)", f, a, d }')
{
  if [ -z "$HAND" ]; then
    printf -- '- バージョンは `%s` にしました。\n' "$VERSION"
  else
    printf -- '- %s は `main` で version 以外も変えているため、version を自動で変えていません。手で `%s` にしてください。\n' "$(ticks <<<"$HAND")" "$VERSION"
  fi
  if [ -n "$AUTO" ]; then printf -- '- %s の version の衝突は自動で解決しました。\n' "$(ticks <<<"$AUTO")"; fi
  if [ -n "$MANUAL" ]; then printf -- '- 手で直すファイルは %s です。\n' "$(ticks <<<"$MANUAL")"; fi
  if [ -z "$AUTO$MANUAL" ]; then printf -- '- 衝突はありませんでした。\n'; fi
} >"$TMP/impact.md"

{
  printf '## %s: cursor/plugins@%s (%s → %s)\n\n' "$(date +%F)" "${TO:0:7}" "$MBVER" "$UPVER"
  printf '差分は [%s...%s](%s/compare/%s...%s) です。' "${FROM:0:7}" "${TO:0:7}" "$WEB" "$FROM" "$TO"
  printf 'このツリーに触れた commit は%s件%s で、変更は%s です。\n\n' "$COUNT" "${PRS:+ ($PRS)}" "$SIZE"
  cat "$TMP/commits.md"
  printf '\n### このフォークへの影響\n\n'
  cat "$TMP/impact.md"
  echo
} >"$TMP/entry.md"
git cat-file -p "$MAIN:UPSTREAM_LOG.md" |
  awk -v entry="$TMP/entry.md" '!n && /^## / { while ((getline line < entry) > 0) print line; n = 1 } 1' >"$TMP/log.md"
git update-index --cacheinfo "100644,$(git hash-object -w "$TMP/log.md"),UPSTREAM_LOG.md"

TITLE="Merge upstream cursor/plugins@${TO:0:7} (pstack $UPVER)"
MERGED=$(git commit-tree "$(git write-tree)" -p "$MAIN" -p "$UP" -m "$TITLE")
unset GIT_INDEX_FILE

# Never overwrite the branch: conflict fixes may have been pushed to it.
REMOTE=$(git ls-remote origin "refs/heads/$BRANCH")
if [ -n "$REMOTE" ]; then
  echo "$BRANCH already exists on origin; opening the PR from it as is."
else
  git push origin "$MERGED:refs/heads/$BRANCH"
fi

{
  printf 'cursor/plugins の `%s` を cursor/plugins@%s から cursor/plugins@%s まで取り込みます (pstack %s → %s)。' "$TREE" "${FROM:0:7}" "${TO:0:7}" "$MBVER" "$UPVER"
  printf '差分は [%s...%s](%s/compare/%s...%s) です。\n\n## 取り込む commit\n\n' "${FROM:0:7}" "${TO:0:7}" "$WEB" "$FROM" "$TO"
  head -n 10 "$TMP/commits.md" |
    sed -E -e 's/(^|[^[:alnum:]_/])#([0-9]+)/\1cursor\/plugins#\2/g' -e 's/(^|[^[:alnum:]_`])@([[:alnum:]_-]+)/\1`@\2`/g'
  if [ "$COUNT" -gt 10 ]; then printf -- '- ほか%s件は差分のリンクで見てください。\n' "$((COUNT - 10))"; fi
  printf '\n## バージョンと衝突\n\n'
  cat "$TMP/impact.md"
  if [ -n "$MANUAL" ]; then
    printf '\n## 衝突の直し方\n\nこの PR は draft です。次の手順で直してから `gh pr ready` を実行してください。\n\n'
    printf '```sh\ngit fetch origin\ngit switch %s\n# 衝突マーカーを消して直す\ngit commit -am "Resolve conflicts with upstream"\ngit push origin %s\ngh pr ready\n```\n' "$BRANCH" "$BRANCH"
  fi
  printf '\n## マージの前に\n\n'
  printf -- '- `UPSTREAM_LOG.md` の先頭に、事実だけを並べたエントリを入れました。変更の要約とこのフォークへの影響を書き足してからマージしてください。\n'
  printf -- '- マージは "Create a merge commit" で行ってください。squash や rebase では `main` の履歴から `upstream` が外れ、次の同期で取り込み済みの変更をもう一度取り込みます。\n'
} >"$TMP/body.md"

PR_URL=$(gh pr create --base main --head "$BRANCH" --title "$TITLE" --body-file "$TMP/body.md" ${MANUAL:+--draft})
echo "opened $PR_URL"

gh pr list --state open --json number,headRefName \
  --jq '.[] | select(.headRefName | startswith("sync/upstream-")) | "\(.number) \(.headRefName)"' >"$TMP/open"
while read -r n head; do
  [ "$head" = "$BRANCH" ] || gh pr close "$n" --comment "$PR_URL に置き換えました。"
done <"$TMP/open"
