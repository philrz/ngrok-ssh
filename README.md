# ngrok-ssh

Log in over SSH to a live GitHub-hosted Actions runner (Ubuntu, macOS or Windows), so you can check firsthand what's installed on it and how things behave there.

Each workflow starts `sshd` on the runner, authorizes your public key, opens an [ngrok](https://ngrok.com/) TCP tunnel to port 22, and then keeps the runner alive until the time you picked runs out or you cancel the run.

## Connecting

From a terminal in this repo:

```sh
./connect.sh windows-2025
```

This starts the Windows workflow on a `windows-2025` runner, waits for the tunnel, and logs you in. Once GitHub assigns a runner, the tunnel is usually up in 20–40 seconds (up to about 2 minutes on some images). Getting a runner is usually quick, but a macOS one can take 10 minutes or more. `connect.sh` waits that out, and pressing Ctrl-C while it waits cancels the run it started. When GitHub is short of a particular macOS image, it can give up after 15 minutes and fail the run with "The job was not acquired by Runner of type hosted even after multiple attempts". If that happens, try a different macOS image.

On Windows you land in an elevated PowerShell 7 session, elsewhere in bash. When you log out, `connect.sh` prints how to reconnect (`./connect.sh -a <run id>`) and how to end the run (`gh run cancel <run id> -R philrz/ngrok-ssh`).

To run one command instead of logging in, put it after the runner image:

```sh
./connect.sh windows-2025 winget --version
```

`./connect.sh -h` lists the options, such as `-m` for how many minutes to keep the tunnel open (default 120).

Or from the web: on the Actions tab, pick one of the "ngrok SSH tunnel" workflows, click "Run workflow", and pick a runner image. Once the "Start SSH via ngrok" step finishes, the run's summary page shows the `ssh` command.

## Runners

| Workflow | Runner images |
|---|---|
| ngrok SSH tunnel (Ubuntu) | `ubuntu-26.04`, `ubuntu-24.04` (default), `ubuntu-22.04`, and `-arm` versions of each |
| ngrok SSH tunnel (macOS) | `macos-26` (default), `macos-15`, `macos-26-intel`, `macos-15-intel` |
| ngrok SSH tunnel (Windows) | `windows-2025` (default), `windows-2022`, `windows-11-arm` |

These are all free for a public repo. [GitHub's list](https://github.com/actions/runner-images#available-images) shows what's current. The larger runners (`-large`, `-xlarge`) cost money, so they're left out.

## One-time setup

1. In your [ngrok dashboard](https://dashboard.ngrok.com/get-started/your-authtoken), copy your authtoken into a repository secret named `NGROK_TOKEN`.
2. Make a key pair just for this: `ssh-keygen -t ed25519 -f ~/.ssh/ngrok -C ngrok-ssh`. Put the contents of `~/.ssh/ngrok.pub` into a repository secret named `NGROK_SSH_PUBLIC_KEY`.
3. For `connect.sh`, install the [GitHub CLI](https://cli.github.com/) and log in with `gh auth login`.

## Good to know

- **Key-only logins.** This repo is public, so anyone can read a run's log, including the tunnel's address. That's why no workflow sets a password, on any OS.
- **Host keys.** `connect.sh` checks the runner's host key against the one the run published, and it doesn't save it in `~/.ssh/known_hosts`. If you paste the `ssh` command from a run's page instead, ssh asks you to accept the host key. A later run that happens to get the same ngrok address then triggers a "host key changed" error. Adding `-o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=accept-new` avoids both.
- **Time limit.** GitHub ends any job after 6 hours, so the tunnel stays open for at most 350 minutes.
- **More than one at a time.** Two tunnels on different runners have been open at the same time without trouble.
- **Your session isn't a workflow step.** Anything the workflow sets for later steps (`$GITHUB_ENV`, `$GITHUB_PATH`) doesn't reach an SSH session.
