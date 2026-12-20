#!/bin/sh
# usage: demo.sh WORKTREE REPO WORKFLOWPATH
set -u
w=$1; repo=$2; wf=$3
cd "$w"
entry=$PWD/.work/tmp/buildlib/ci-filter/run
table=scripts/ci/changed-paths.txt
head=$(git rev-parse HEAD); parent=$(git rev-parse HEAD^1)
export GH_TOKEN=$(gh auth token 2>/dev/null)
run() { # LABEL ENV...
  label=$1; shift
  printf '%s => ' "$label"
  env GITHUB_REPOSITORY=$repo GITHUB_WORKFLOW_REF=$repo/$wf@refs/heads/main FILTER_MODE=changes FILTER_TABLE=$table "$@" "$entry" action 2>&1 | tr '\n' ' '
  echo
}
echo "HEAD=$head parent=$parent"
git diff --name-only --no-renames "$parent" "$head" | tr '\n' ' '; echo
run 'unknown path (paths mode)' true
"$entry" paths $table brand-new-file.xyz | tr '\n' ' '; echo
run 'push onto its parent whose push run passed (real lookup)' GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main CHANGES_BEFORE=$parent
run 'push, base commit unreachable/not the parent' GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main CHANGES_BEFORE=1111111111111111111111111111111111111111
run 'push of a new branch (before is zeros)' GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/new CHANGES_BEFORE=0000000000000000000000000000000000000000
run 'workflow_dispatch' GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/main
run 'push tag' GITHUB_EVENT_NAME=push GITHUB_REF=refs/tags/v1 CHANGES_BEFORE=$parent
run 'push whose parent has no passing run (fake parent sha as before = parent but repo lookup fails)' GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main CHANGES_BEFORE=$parent GH_TOKEN=bad
