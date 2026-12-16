#!/usr/bin/env bash
# Start an SSH tunnel on a GitHub-hosted runner and log in to it.
#
#   ./connect.sh [-m minutes] [-r branch] [-n] <runner> [command]
#   ./connect.sh [-n] -a <run id> [command]
#
#   <runner>  a runner image from the workflows' menus, e.g. windows-2025
#   command   run this on the runner instead of logging in
#   -m        minutes to keep the tunnel open (default 120, at most 350)
#   -r        run the workflow from this branch instead of main
#   -n        print the ssh command instead of connecting
#   -a        connect to the tunnel of a run that's already going
#
# Needs gh, logged in to an account that can run this repo's workflows.
set -euo pipefail

repo=${NGROK_SSH_REPO:-philrz/ngrok-ssh}
key=${NGROK_SSH_KEY:-$HOME/.ssh/ngrok}
minutes=120
ref=
connect=yes
run=
ours=no

usage() {
  sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 1
}

while getopts a:m:nr:h opt; do
  case "$opt" in
    a) run=$OPTARG ;;
    m) minutes=$OPTARG ;;
    n) connect=no ;;
    r) ref=$OPTARG ;;
    *) usage ;;
  esac
done
shift $((OPTIND - 1))

if [[ -z "$run" ]]; then
  [[ $# -ge 1 ]] || usage
  runner=$1
  shift
  case "$runner" in
    ubuntu-*)  workflow=ngrok-ubuntu.yml ;;
    macos-*)   workflow=ngrok-macos.yml ;;
    windows-*) workflow=ngrok-windows.yml ;;
    *) echo "Not a runner this repo knows: $runner" >&2; exit 1 ;;
  esac

  args=(-R "$repo" -f run-on="$runner" -f minutes="$minutes")
  if [[ -n "$ref" ]]; then
    args+=(--ref "$ref")
  fi
  started=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  out=$(gh workflow run "$workflow" "${args[@]}" 2>&1) || { echo "$out" >&2; exit 1; }
  run=$(grep -oE 'actions/runs/[0-9]+' <<< "$out" | head -1 | cut -d/ -f3) || true
  # Older gh versions don't print the new run's URL, so look for it.
  for _ in $(seq 10); do
    [[ -n "$run" ]] && break
    sleep 3
    run=$(gh run list -R "$repo" -w "$workflow" -e workflow_dispatch -L 5 \
      --json databaseId,createdAt \
      --jq "[.[] | select(.createdAt >= \"$started\")] | last | .databaseId // empty")
  done
  if [[ -z "$run" ]]; then
    echo "Started the workflow but couldn't find its run. Check https://github.com/$repo/actions" >&2
    exit 1
  fi
  ours=yes
fi

# If this script started the run and stops before connecting (it gives up,
# or you press Ctrl-C), cancel the run so it doesn't keep a runner busy.
cancel_ours() {
  if [[ "$ours" == yes ]]; then
    echo "Canceling run $run" >&2
    gh run cancel "$run" -R "$repo" > /dev/null 2>&1 || true
  fi
}
trap 'echo; cancel_ours; exit 130' INT

echo "Run: https://github.com/$repo/actions/runs/$run"
cmd=
hostkey=
status=
phase=
started_secs=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
while :; do
  status=$(gh run view "$run" -R "$repo" --json status --jq .status 2> /dev/null) || true
  # The workflow uploads the ssh command and host key as an artifact named
  # "tunnel" once the tunnel is open.
  artifact=$(gh api "repos/$repo/actions/runs/$run/artifacts" \
    --jq '.artifacts[] | select(.name == "tunnel") | .id' 2> /dev/null) || true
  if [[ -n "$artifact" ]] &&
    gh api "repos/$repo/actions/artifacts/$artifact/zip" > "$tmp/tunnel.zip" 2> /dev/null; then
    tunnel=$(unzip -p "$tmp/tunnel.zip" tunnel.txt)
    cmd=$(sed -n 's/^ssh=//p' <<< "$tunnel")
    hostkey=$(sed -n 's/^hostkey=//p' <<< "$tunnel")
    break
  fi
  case "$status" in
    completed)
      echo
      echo "The run ended without opening a tunnel." >&2
      # When GitHub never assigns a runner, there's no log, and the reason is
      # only in the job's annotations.
      job=$(gh api "repos/$repo/actions/runs/$run/jobs" --jq '.jobs[0].id // empty' 2> /dev/null) || true
      if [[ -n "$job" ]]; then
        gh api "repos/$repo/check-runs/$job/annotations" \
          --jq '.[] | "\(.annotation_level): \(.message)"' >&2 2> /dev/null || true
      fi
      log=$(gh run view "$run" -R "$repo" --log-failed 2>&1 | tail -40) || true
      if [[ -n "$log" ]]; then
        echo "The end of its log:" >&2
        echo "$log" >&2
      fi
      exit 1
      ;;
    in_progress)
      # Time only the runner's setup, not the wait for a runner, which for
      # macOS can be long.
      if [[ "$phase" != setup ]]; then
        [[ -n "$phase" ]] && echo
        echo -n "Waiting for the tunnel"
        phase=setup
      fi
      started_secs=$((started_secs + 5))
      if ((started_secs > 600)); then
        echo
        echo "Gave up after 10 minutes without a tunnel. Check the run's page." >&2
        cancel_ours
        exit 1
      fi
      ;;
    *)
      if [[ "$phase" != queued ]]; then
        echo -n "Waiting for GitHub to assign a runner (Ctrl-C to give up)"
        phase=queued
      fi
      ;;
  esac
  echo -n .
  sleep 5
done
echo
if [[ "$status" == completed ]]; then
  echo "That run has ended, so its tunnel is closed." >&2
  exit 1
fi
trap - INT

# The workflow publishes "ssh -i ~/.ssh/ngrok -p <port> <user>@<host>".
read -r _ _ _ _ port target <<< "$cmd"

if [[ "$connect" == no ]]; then
  echo "$cmd"
  [[ -n "$hostkey" ]] && echo "Host key: $hostkey"
  exit 0
fi

# Check the runner's host key against the one the workflow published, without
# touching ~/.ssh/known_hosts. ngrok reuses host:port pairs across runs, so
# saved entries would only cause "host key changed" errors later.
known_hosts=$tmp/known_hosts
if [[ -n "$hostkey" ]]; then
  echo "$hostkey" > "$known_hosts"
  hostcheck=yes
else
  echo "The run didn't publish a host key, so it can't be checked." >&2
  hostcheck=no
fi

ssh -i "$key" -o IdentitiesOnly=yes -o UserKnownHostsFile="$known_hosts" \
  -o StrictHostKeyChecking="$hostcheck" -o ServerAliveInterval=30 \
  -p "$port" "$target" "$@" || true

echo
echo "To reconnect:   ./connect.sh -a $run"
echo "To end the run: gh run cancel $run -R $repo"
