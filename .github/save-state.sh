#!/usr/bin/env bash
# Commits the saved state and the app feed and pushes them to this run's branch.
#
# Somebody may have pushed meanwhile: a merge, or an edition corrected by hand.
# The state exists only here, and unless it is saved the next run sends the
# same edition again; the feed can be written anew from it. So the state goes
# on top of whatever was pushed, and the feed is written again there, which
# keeps corrected files. Only a state that was changed on the remote too stops
# this: newer state is never overwritten, and nothing is ever force-pushed.
set -euo pipefail
branch=$GITHUB_REF_NAME

stage() {
  git add state/state.json
  # The encrypted subscriber file always goes in the same commit as the state
  # that refers to it.
  if [ -f state/state.private.enc ]; then git add state/state.private.enc; fi
  if [ -d feed ]; then git add feed; fi
}

commit() {
  git commit -q -m "state: run for $(TZ=Asia/Dhaka date +%F)"
}

saved() {
  echo "State saved."
  echo "pushed=true" >> "$GITHUB_OUTPUT"
  exit 0
}

if [ ! -f state/state.json ]; then
  echo "No state file was produced; nothing to commit."
  exit 0
fi
git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
stage
if git diff --cached --quiet; then
  echo "State unchanged."
  exit 0
fi
commit

for pause in ${SAVE_STATE_PAUSES:-5 10 20 40 80 160}; do
  if git push origin "HEAD:$branch"; then saved; fi
  echo "The push was refused or didn't arrive; next try in $pause seconds."
  sleep "$pause"
  git fetch origin "$branch" || continue
  mine=$(git rev-parse HEAD) theirs=$(git rev-parse FETCH_HEAD)
  if git merge-base --is-ancestor "$mine" "$theirs"; then saved; fi
  if git merge-base --is-ancestor "$theirs" "$mine"; then continue; fi
  if ! git diff --quiet "$mine~1" "$theirs" -- state; then
    echo "::error::state/ changed on the remote too. Not overwriting newer state. The state from this run is in the workflow artifact."
    exit 1
  fi
  echo "Something else was pushed meanwhile; the state goes on top of it."
  git reset -q --hard "$theirs"
  git checkout -q "$mine" -- state
  if ! git diff --quiet "$mine~1" "$mine" -- feed; then
    python -m app feed > /dev/null || [ $? -eq 4 ] || echo "::warning::The app feed couldn't be written again. The next run makes up for it."
  fi
  stage
  if git diff --cached --quiet; then saved; fi
  commit
done
if git push origin "HEAD:$branch"; then saved; fi
echo "::error::Could not push the state. The state from this run is in the workflow artifact."
exit 1
