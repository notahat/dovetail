# Dovetail dev container

A Linux container for working on dovetail, with Claude Code running inside
it in auto mode and its own sandbox turned off. The container is the safety
boundary instead: Claude can change the repo and run anything it likes in
the container, but it can't see the rest of the Mac.

## How it fits together

```
Mac                                       Linux container (dovetail-dev)
───                                       ──────────────────────────────
Rex.app ──── ssh ────────────────────────▶ sshd + Rex server
Zed ──────── ssh (remote project) ───────▶ ocamllsp, dune, Claude Code
1Password ssh agent ──── forwarded ──────▶ git commit signing
~/src/dovetail ◀──── bind mount ────────▶ same path inside
                                          _build on its own volume
```

The container runs sshd and a Rex server for the image's `opam` user, and
listens for ssh on `localhost:2222`. Rex.app treats it as a remote host:
every terminal you open on that host runs inside the container. So does
everything Claude starts, including the panes it opens with `rex`, which
talk to the container's Rex server and never to the Mac's.

The repo is bind-mounted at the same path it has on the Mac, so edits on
either side are the same files. `_build` is the exception. It gets a
volume of its own inside the container, because Linux and macOS build
output can't share a directory. The Mac's `_build` is untouched.

Zed connects over ssh as a remote project, so `ocamllsp` and
`ocamlformat` run in the container against the Linux build.

Commits made in the container are signed with your usual 1Password key.
The 1Password ssh agent is forwarded in, and git signs through it, so each
commit asks for Touch ID on the Mac. Your private key never enters the
container, but anything there can ask the agent to use it, for ssh logins
as well as signing. 1Password's approval prompt is what stops that
happening unseen, so it only protects you for as long as 1Password
doesn't remember an earlier approval. Pushing
happens from the Mac by convention, not because the container can't.

Claude's config lives on its own volume, so your login and settings
survive restarts. Your global `CLAUDE.md` and the `dune-watcher` skill come
from your dotfiles, mounted read-only, so edits on the Mac show up inside.
This project's Claude memory folder is shared read-write with the Mac,
so Claude has one memory whichever side it runs on.

## What's mounted where

| Inside the container | Comes from | Access |
| --- | --- | --- |
| `/Users/notahat/src/dovetail` | the repo on the Mac | read-write |
| `/Users/notahat/src/dovetail/_build` | volume `dovetail-dev-build` | read-write |
| `/home/opam/.claude` | volume `dovetail-dev-claude` | read-write |
| `/home/opam/.claude/projects/<project>/memory` | the Mac's memory folder for this project | read-write |
| `/home/opam/dotfiles-claude` | `~/.dotfiles/config/claude` | read-only |
| `/etc/ssh/host-keys` | volume `dovetail-dev-host-keys` | read-write |
| `$SSH_AUTH_SOCK` | the 1Password ssh agent | uses your key, after 1Password approves |

The volumes survive a container restart; everything else in the
container goes back to the image.

## Files in this folder

| File | What it does |
| --- | --- |
| `Containerfile` | Builds the image: OCaml toolchain, project dependencies, Rex, sshd, Claude Code. |
| `start` | Runs the container with the mounts and the agent forwarding above. |
| `entrypoint` | Runs at container start: fixes volume ownership, sets up Claude's config, starts the Rex server, then runs sshd. |
| `claude-setup` | Links `CLAUDE.md` and skills into Claude's config and installs the Rex skill and hook. |
| `claude-settings.json` | Claude's settings inside the container: auto mode, sandbox off. Copied in only the first time. |
| `gitconfig`, `allowed-signers` | Git identity and signing config for `opam`. |
| `sshd_config`, `authorized_keys` | Key-only ssh login as `opam`, with your public key. |

## How to set it up the first time

You need Apple's `container` CLI, Rex.app, and the 1Password ssh agent
turned on. Run these from the repo root.

1. Build the image. The first build compiles the OCaml dependencies and
   takes a few minutes.

   ```sh
   container build -t dovetail-dev -f dev/Containerfile .
   ```

2. Start the container.

   ```sh
   dev/start
   ```

3. Add the container as a remote host in Rex.app. Open the command
   palette, run **Add Remote Host…**, enter
   `ssh://opam@127.0.0.1:2222`, and call it `dovetail-dev`. 1Password asks
   you to approve the ssh login.

   If you also want the `rex` command on the Mac to reach it, add it
   there too. The app and the command line keep separate host lists.

   ```sh
   rex hosts add dovetail-dev ssh://opam@127.0.0.1:2222
   ```

4. Log in to Claude. In Rex.app, run **Switch Host**, pick
   `dovetail-dev`, open a terminal, and run `claude`. Work through the
   first-run screens and log in. If the login link doesn't open a
   browser, copy it into one on the Mac.

5. Open the project in Zed. Add a remote project over ssh at
   `ssh://opam@127.0.0.1:2222`, with the folder
   `/Users/notahat/src/dovetail`.

## How to start working

1. If the Mac has restarted since you last used it, start the container
   with `dev/start`. It doesn't start on its own.
2. In Rex.app, switch to the `dovetail-dev` host and open a terminal in
   the repo.
3. Run `claude`. It starts in auto mode.

When Claude commits, Touch ID comes up on the Mac. Push from the Mac as
usual.

## How to change the container

After editing anything in `dev/`, rebuild the image and restart the
container:

```sh
container build -t dovetail-dev -f dev/Containerfile .
container stop dovetail-dev
dev/start
```

Restarting ends every open Rex session on the host, Claude sessions
included. The volumes keep Claude's login, the build output and the ssh
host key.

The same steps update Claude Code. Claude updates itself inside a running
container, but a restart goes back to the version installed in the image,
so rebuild to keep a newer one.

## How to check that it's working

From a terminal on the `dovetail-dev` host:

- `uname -a` reports Linux.
- `ssh-add -L` lists your 1Password key.
- `rex whoami` reports a server under `/home/opam`.
- `dune build && dune runtest` passes.

If Rex.app can't connect, look under **Settings > Remote Hosts** for the
error. If the container isn't running, `container list` won't show
`dovetail-dev`; start it with `dev/start`. If it stops right after
starting, the entrypoint failed. Because `dev/start` uses `--rm`, the
container and its log are gone by then, so rerun the `container run`
command from `dev/start` without `--detach` to see the error.
