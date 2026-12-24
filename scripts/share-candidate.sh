#!/usr/bin/env bash
set -euo pipefail

repo_slug="MadhuPurusho/ember"
run_id="${1:-}"
runs_directory="${2:-}"
repo_root="${3:-}"

if [[ -z "$run_id" || -z "$runs_directory" || -z "$repo_root" ]]; then
  echo "Usage: share-candidate.sh RUN_ID RUNS_DIRECTORY REPOSITORY_ROOT" >&2
  exit 2
fi
for command_name in gh git python3; do
  if ! command -v "$command_name" >/dev/null 2>&1; then
    echo "Install $command_name to submit a community candidate." >&2
    exit 1
  fi
done
if ! gh auth status >/dev/null 2>&1; then
  echo "Sign in with GitHub CLI first: gh auth login" >&2
  exit 1
fi

login="$(gh api user --jq .login)"
run_file="$runs_directory/$run_id.json"
weights_file="$runs_directory/$run_id.weights"
if [[ ! -f "$run_file" || ! -f "$weights_file" ]]; then
  echo "The promoted training candidate or its weights are missing." >&2
  exit 1
fi

gh repo fork "$repo_slug" --clone=false --remote=false >/dev/null 2>&1 || true
if [[ "$login" == "MadhuPurusho" ]]; then
  push_repo="$repo_slug"
else
  push_repo="$login/ember"
  gh repo view "$push_repo" >/dev/null
fi

git -C "$repo_root" fetch --no-tags "https://github.com/$repo_slug.git" main
base_sha="$(git -C "$repo_root" rev-parse FETCH_HEAD)"
temporary="$(mktemp -d "${TMPDIR:-/tmp}/ember-candidate.XXXXXX")"
worktree="$temporary/worktree"
title="Trained engine candidate $run_id"
existing="$(gh pr list --repo "$repo_slug" --author "$login" --state open \
  --search "in:title $title" --json url --jq '.[0].url // empty')"
if [[ -n "$existing" ]]; then
  echo "Candidate pull request already exists: $existing"
  exit 0
fi
branch="candidate-${login}-${run_id}-$(date +%s)"
cleanup() {
  git -C "$repo_root" worktree remove --force "$worktree" >/dev/null 2>&1 || true
  git -C "$repo_root" branch -D "$branch" >/dev/null 2>&1 || true
  rm -rf "$temporary"
}
trap cleanup EXIT
git -C "$repo_root" worktree add --detach "$worktree" "$base_sha" >/dev/null
git -C "$worktree" switch -c "$branch" >/dev/null

candidate_file="$temporary/champion.json"
base_file="$temporary/base-champion.json"
git -C "$worktree" show "$base_sha:shared/champion.json" > "$base_file"
python3 - "$run_file" "$weights_file" "$base_file" "$candidate_file" <<'PY'
import json
import math
import pathlib
import re
import sys

run_path, weights_path, base_path, output_path = map(pathlib.Path, sys.argv[1:])
run = json.loads(run_path.read_text(encoding="utf-8"))
base = json.loads(base_path.read_text(encoding="utf-8"))
if run.get("mode") not in {"train", "train-sf", "train-pgn"}:
    raise SystemExit("Only a trained candidate can be shared.")
if not run.get("id"):
    raise SystemExit("Training run metadata is missing its ID.")

run_id = run["id"]
runs_directory = run_path.parent
if (runs_directory / "champion").read_text(encoding="utf-8").strip() != run_id:
    raise SystemExit("This candidate is not the currently promoted local champion.")
validations = []
for path in runs_directory.glob("*.json"):
    try:
        result = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        continue
    if result.get("mode") == "validate" and result.get("player") == run_id:
        validations.append(result)
validation = next((item for item in validations if item.get("state") == "Promoted"), None)
if validation is None:
    raise SystemExit("Local paired validation must promote the candidate before sharing.")

weights = [float(value) for value in weights_path.read_text(encoding="utf-8").split()]
if len(weights) != 13 or any(not math.isfinite(value) or abs(value) > 3000 for value in weights):
    raise SystemExit("Candidate weights do not match the accepted 13-value format.")
parent = base.get("version")
if not isinstance(parent, str) or not re.fullmatch(r"[A-Za-z0-9._-]{1,80}", parent):
    raise SystemExit("The current community champion has an invalid version.")

evidence_keys = (
    "id", "build", "machine", "opponent", "budget", "wins", "draws", "losses",
    "total", "rating", "low", "high", "state",
)
evidence = {key: validation[key] for key in evidence_keys if key in validation}
candidate = {
    "schema_version": 1,
    "version": f"candidate-{run_id}",
    "parent_version": parent,
    "weights": weights,
    "submission": {
        "training_run": run_id,
        "training_mode": run.get("mode"),
        "local_validation": evidence,
        "note": "Local evidence is informational; the repository reruns paired validation before merge.",
    },
}
output_path.write_text(json.dumps(candidate, indent=2) + "\n", encoding="utf-8")
PY

cp "$candidate_file" "$worktree/shared/champion.json"
git -C "$worktree" add shared/champion.json
git -C "$worktree" -c user.name="$login" \
  -c user.email="$login@users.noreply.github.com" \
  commit -m "Submit trained community candidate" >/dev/null
git -C "$worktree" -c credential.helper='!gh auth git-credential' \
  push "https://github.com/$push_repo.git" "$branch"

body="$temporary/pull-request.md"
cat > "$body" <<EOF
This proposal contains a trained Ember evaluation candidate.

- The local app promoted it against its current champion.
- The `Candidate validation` workflow checks the parent version and reruns paired games against the current community champion.
- Only the candidate weights are included. Local games and PGN files stay on the contributor's computer.
- A maintainer reviews the result before it can enter `main`.
EOF
gh pr create --repo "$repo_slug" --head "$login:$branch" --base main \
  --title "$title" --body-file "$body"
