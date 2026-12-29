# sudoguard

Temporary passwordless sudo for users who already have full sudo access.

    sudo ./sudoguard allow alice -d 4   # 4 hours (default 1)
    sudo ./sudoguard decline alice      # ask for the password again

Writes `/etc/sudoers.d/zz-sudoguard-<uid>` with `NOTAFTER` and `NOPASSWD`; sudo itself enforces the expiry.
Group membership and other sudoers rules are never changed. Needs sudo 1.8.20 or newer.

**Ubuntu 25.10 and later** default to sudo-rs, which has no `NOTAFTER`. Switch to the original sudo first:

    sudo update-alternatives --set sudo /usr/bin/sudo.ws

Removing someone's sudo rights? Run `decline` too, or an active grant lasts until it expires.

Build: `./build.sh` (output in `dist/`). Test: `./test.sh` (needs podman).
