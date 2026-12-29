# sudoguard

Temporary passwordless sudo for users who already have full sudo access.

Install or update (Linux amd64/arm64, macOS arm64):

    curl -fsSL https://raw.githubusercontent.com/ipsnl/ips-sudo-guard/main/install.sh | sh

Use:

    sudoguard allow alice -d 4   # 4 hours (default 1)
    sudoguard decline alice      # ask for the password again
    sudoguard status alice       # on or off, and the time left
    sudoguard add alice          # give full sudo, with password
    sudoguard remove alice       # take sudo away, passwordless access included

Asks for your sudo password when needed; running it with `sudo` works too.
If sudo is not installed, `allow` and `add` offer to install it with apt-get or dnf (using `su` to become root).

Writes `/etc/sudoers.d/zz-sudoguard-<uid>` with `NOTAFTER` and `NOPASSWD`; sudo itself enforces the expiry.
Other sudoers rules are never changed. Needs sudo 1.8.20 or newer.

**Ubuntu 25.10 and later** default to sudo-rs, which has no `NOTAFTER`. Switch to the original sudo first:

    sudo update-alternatives --set sudo /usr/bin/sudo.ws

`add` and `remove` change membership of the `sudo`, `wheel` or `admin` (macOS) group. Sessions that are already
open keep their old rights until logout. `remove` refuses to remove the group's last member.

Build: `./build.sh` (output in `dist/`). Test: `./test.sh` (needs podman).
