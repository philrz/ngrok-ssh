#!/usr/bin/env bash
# Get sshd ready on a Linux or macOS runner and authorize our public key.
# (setup_sshd.ps1 does the same on Windows.)
set -euo pipefail

: "${SSH_PUBLIC_KEY:?Set the NGROK_SSH_PUBLIC_KEY repository secret}"

# sshd ignores authorized_keys when the home directory is group or world
# writable, which it is on the Linux runners.
chmod go-w "$HOME"
mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"
echo "$SSH_PUBLIC_KEY" >> "$HOME/.ssh/authorized_keys"
chmod 600 "$HOME/.ssh/authorized_keys"

case "$RUNNER_OS" in
  Linux)
    if ! command -v sshd > /dev/null && [[ ! -x /usr/sbin/sshd ]]; then
      sudo apt-get update -q
      sudo apt-get install -y -q openssh-server
    fi
    # Run sshd as a plain service. Ubuntu 24.04 and later start it on demand
    # through ssh.socket instead, which didn't accept connections through the
    # tunnel.
    sudo systemctl disable --now ssh.socket 2> /dev/null || true
    sudo systemctl enable --now ssh.service
    ;;
  macOS)
    # Remote Login is already on in GitHub's macOS images.
    ;;
esac

if ! nc -z 127.0.0.1 22; then
  echo "::error::Nothing is listening on port 22"
  exit 1
fi
echo "sshd is listening on port 22"
