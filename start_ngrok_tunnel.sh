#!/usr/bin/env bash
# Download the ngrok agent, open a TCP tunnel to this runner's port 22, and
# print the ssh command for it. Runs on the Linux, macOS and Windows runners
# (on Windows, in the Git Bash that Actions uses for "shell: bash").
set -euo pipefail

: "${NGROK_AUTHTOKEN:?Set the NGROK_TOKEN repository secret}"

case "$RUNNER_OS/$RUNNER_ARCH" in
  Linux/X64)     pkg=linux-amd64.tgz ;;
  Linux/ARM64)   pkg=linux-arm64.tgz ;;
  macOS/X64)     pkg=darwin-amd64.zip ;;
  macOS/ARM64)   pkg=darwin-arm64.zip ;;
  Windows/X64)   pkg=windows-amd64.zip ;;
  Windows/ARM64) pkg=windows-arm64.zip ;;
  *)
    echo "::error::No ngrok agent for $RUNNER_OS/$RUNNER_ARCH"
    exit 1
    ;;
esac

# Not a hidden directory, since upload-artifact skips those.
mkdir -p ngrok-agent
cd ngrok-agent
curl -fsSL --retry 3 -o "ngrok-$pkg" "https://bin.equinox.io/c/bNyj1mQVY4c/ngrok-v3-stable-$pkg"
case "$pkg" in
  *.tgz)
    tar xzf "ngrok-$pkg"
    ;;
  windows-*)
    # Git Bash on the Windows runners has no unzip.
    pwsh -NoProfile -Command "Expand-Archive -Force -Path 'ngrok-$pkg' -DestinationPath ."
    ;;
  *)
    unzip -oq "ngrok-$pkg"
    ;;
esac
./ngrok version

# The agent reads NGROK_AUTHTOKEN from the environment, and keeps running after
# this step ends.
rm -f ngrok.log
./ngrok tcp 22 --log ngrok.log > /dev/null 2>&1 &
pid=$!

url=
for _ in $(seq 30); do
  sleep 1
  url=$(grep -o 'url=tcp://[^ ]*' ngrok.log 2> /dev/null | head -1 | sed 's/^url=tcp:\/\///') || true
  if [[ -n "$url" ]] || ! kill -0 "$pid" 2> /dev/null; then
    break
  fi
done
if [[ -z "$url" ]]; then
  echo "::error::ngrok didn't open a tunnel (see its log below)"
  cat ngrok.log || true
  exit 1
fi

host=${url%:*}
port=${url##*:}
user=$(whoami)
cmd="ssh -i ~/.ssh/ngrok -p $port $user@$host"

hostkey=
for f in /etc/ssh/ssh_host_ed25519_key.pub /c/ProgramData/ssh/ssh_host_ed25519_key.pub; do
  if [[ -r "$f" ]]; then
    hostkey="[$host]:$port $(cut -d' ' -f1,2 "$f")"
    break
  fi
done

# The workflow uploads this file as an artifact for connect.sh, which can
# download it while the job is still running (unlike logs and annotations).
{
  echo "ssh=$cmd"
  echo "hostkey=$hostkey"
} > tunnel.txt
echo "$cmd"

{
  echo "### Connect"
  echo
  echo '```'
  echo "$cmd"
  echo '```'
  if [[ -n "$hostkey" ]]; then
    echo
    echo "Host key (connect.sh checks it for you):"
    echo
    echo '```'
    echo "$hostkey"
    echo '```'
  fi
  echo
  echo "The tunnel stays open until the time you picked runs out, or until you cancel this run."
} >> "$GITHUB_STEP_SUMMARY"
