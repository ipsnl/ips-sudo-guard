# sudoguard

Temporary passwordless sudo for users who already have full sudo access.

Install or update (Linux and macOS, amd64 and arm64):

    curl -fsSL https://raw.githubusercontent.com/ipsnl/ips-sudo-guard/main/install.sh | sh

Use:

    sudog allow alice -d 4   # 4 hours (default 1)
    sudog decline alice      # ask for the password again
    sudog status alice       # on or off, and the time left
    sudog add alice          # give full sudo, with password
    sudog remove alice       # undo add and allow

Asks for your sudo password when needed; running it with `sudo` works too.
If sudo is not installed, `allow` and `add` offer to install it with apt-get or dnf (using `su` to become root).

Uses two files per user, and never changes groups or other sudoers rules:

- `add` writes `/etc/sudoers.d/sudog-allow-<uid>`: sudo with password, until `remove`.
- `allow` writes `/etc/sudoers.d/zz-sudog-nopass-<uid>` with `NOTAFTER` and `NOPASSWD`; sudo itself enforces the expiry.

`remove` deletes both. If the user still has sudo through a group or another rule, it says so and exits with an error.
You cannot remove yourself.
Needs sudo 1.8.20 or newer.

**Ubuntu 25.10 and later** default to sudo-rs, which has no `NOTAFTER`, so `allow` does not work there. Switch to the original sudo first:

    sudo update-alternatives --set sudo /usr/bin/sudo.ws

Build: `./build.sh` (output in `dist/`). Test: `./test.sh` (needs podman).
