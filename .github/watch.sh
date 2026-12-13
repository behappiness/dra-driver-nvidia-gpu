#!/usr/bin/env bash
# Daily watcher: when upstream releases, push bump/upstream-<tag> with the submodule moved and the queue
# re-applied (patches upstream has merged apply empty and drop out), open a PR (GitHub emails the owner)
# and start that branch's build. If the queue no longer applies, it opens an issue instead.
set -euo pipefail

UPSTREAM=kubernetes-sigs/dra-driver-nvidia-gpu
bot="$APP_SLUG[bot]"
git config --global user.name "$bot"
git config --global user.email "$(gh api "users/$bot" --jq .id)+$bot@users.noreply.github.com"

# The submodule sits on a release tag; the shallow checkout has no tags.
current=$(git ls-remote --tags "https://github.com/$UPSTREAM.git" |
  awk -v c="$(git -C upstream rev-parse HEAD)" '$1 == c {sub("refs/tags/", "", $2); sub(/\^\{\}$/, "", $2); print $2}' | head -1)
latest=$(gh api "repos/$UPSTREAM/releases/latest" --jq .tag_name)
[ "$current" = "$latest" ] && exit 0

branch=bump/upstream-$latest
# A branch without a PR is a proposal a failed run left half done: it is pushed again below.
if gh pr list --head "$branch" --state all --json number --jq '.[0].number' | grep -q .; then
  echo "$branch is already proposed"
  exit 0
fi

git -C upstream fetch --quiet --depth=1 origin tag "$latest"
git -C upstream checkout --quiet "$latest"
if ! git -C upstream am --3way --empty=drop "$PWD"/patches/*.patch; then
  title="Upstream $latest: the patch queue needs a rebase"
  gh issue list --state open --search "\"$title\" in:title" --json number --jq '.[0].number' | grep -q . ||
    gh issue create --title "$title" --body "Rebase by hand (README, How it stays current). Run: $GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"
  exit 0
fi

# A patch upstream merged applies empty and is gone from the log.
applied=$(git -C upstream log --format=%s "$latest..HEAD")
dropped=$(for p in patches/*.patch; do
  subject=$(awk '/^Subject: /{s=$0; sub(/^Subject: \[PATCH[^]]*\] /, "", s); while ((getline l) > 0 && l ~ /^ /) s = s l; print s; exit}' "$p")
  grep -qxF "$subject" <<< "$applied" || echo "- $subject"
done)
git rm --quiet patches/*.patch
git -C upstream format-patch --quiet --zero-commit --no-signature -o "$PWD/patches" "$latest..HEAD"
git -C upstream checkout --quiet "$latest"

body="From $current. Merge once the build is green, then bump the chart to $latest and \`image.tag\` together in the homelab's \`k8s/dra-driver-nvidia-gpu/values.yaml\`."
[ -n "$dropped" ] && body+=$'\n\nDropped, upstream now carries them:\n'"$dropped"
git add upstream patches
git commit --quiet -m "Move the queue to upstream $latest" -m "$body"
git push --quiet --force origin "HEAD:$branch"
gh pr create --head "$branch" --base "$GITHUB_REF_NAME" --title "Upstream $latest" --body "$body"
