#!/bin/bash
# Tests the amd64 binary against real sudo in throwaway containers: ./build.sh && ./test.sh
cd "$(dirname "$0")" || exit 1
inner() {
  set -e
  fail() { echo "FAIL: $*"; exit 1; }
  command -v su >/dev/null || dnf install -y util-linux >/dev/null 2>&1
  group=$(getent group sudo >/dev/null && echo sudo || echo wheel)
  useradd -m alice; useradd -m plain
  if [ ! -e /usr/bin/sudo ]; then
    ! sudog allow alice </dev/null >/dev/null 2>&1 || fail "no answer accepted"
    [ ! -e /usr/bin/sudo ] || fail "installed sudo without a yes"
    ! out=$(echo y | sudog allow alice 2>&1) || fail "granted to a user outside $group"
    [[ -e /usr/bin/sudo && $out == *"does not have full sudo"* ]] || fail "install: $out"
    echo "installed sudo"
  fi
  usermod -aG $group alice
  file=/etc/sudoers.d/zz-sudog-nopass-$(id -u alice)
  nopass() { su alice -c 'sudo -k; sudo -n true' 2>/dev/null; }
  ! nopass || fail "passwordless before allow"
  full() { sudo -n -l -U $1 /bin/sh >/dev/null 2>&1; }
  # Before the sudo-rs switch below, so add and remove are tested with sudo-rs too.
  sudog add plain; full plain || fail "no sudo after add"
  sudog remove plain; ! full plain || fail "sudo after remove"
  if sudo -V | grep -q sudo-rs; then
    ! out=$(sudog allow alice 2>&1) || fail "sudo-rs accepted"
    [[ $out == *update-alternatives* && -z $(ls /etc/sudoers.d | grep sudog) ]] || fail "sudo-rs: $out"
    update-alternatives --set sudo /usr/bin/sudo.ws >/dev/null
  fi
  [[ $(sudog status alice) == *"is off for alice" ]] || fail "status before allow"
  sudog allow alice -d 4
  sudog status alice
  [[ $(su alice -c 'sudog status alice') =~ "is on for alice until ".*\((4h0m0s|3h59m5[0-9]s)\ left\) ]] || fail "status when on"
  nopass || fail "not passwordless after allow"
  [ "$(stat -c %a $file)" = 440 ] || fail mode
  want=$(date -u -d '+4 hours' +%Y%m%d%H); grep -q "NOTAFTER=$want" $file || fail "expiry $(cat $file)"
  sudog allow alice
  want=$(date -u -d '+24 hours' +%Y%m%d%H); grep -q "NOTAFTER=$want" $file || fail "default expiry"
  sed -i 's/NOTAFTER=[0-9]*Z/NOTAFTER=20200101000000Z/' $file
  ! nopass || fail "still passwordless after expiry"
  [[ $(sudog status alice) == *"is off for alice (expired 2020-01-01"* ]] || fail "status after expiry"
  sudo -n -l -U alice /bin/sh >/dev/null || fail "expiry removed sudo"
  sudog allow alice >/dev/null; sudog decline alice; sudog decline alice >/dev/null
  ! nopass || fail "passwordless after decline"
  sudo -n -l -U alice /bin/sh >/dev/null || fail "decline removed sudo"
  # A password typed just before decline must not keep working afterwards.
  # "exit" keeps bash from exec'ing the last sudo, which would change the session sudo caches for.
  echo alice:secret | chpasswd 2>/dev/null; echo secret > /tmp/pw; chmod 644 /tmp/pw
  su alice -c 'sudo -S -v < /tmp/pw && sudo -n true; exit $?' 2>/dev/null || fail "password not cached, so the next check proves nothing"
  ! su alice -c 'sudo -S -v < /tmp/pw; sudog allow alice; sudog decline alice; sudo -n true; exit $?' >/dev/null 2>&1 || fail "cached password survives decline"
  for bad in "allow plain" "allow nobody-here" "allow alice -d 0" "allow alice -d 9999999" "allow alice extra" "decline ../x" "status nobody-here" "add nobody-here" "remove nobody-here" "bogus alice"; do
    ! sudog $bad >/dev/null 2>&1 || fail "accepted: $bad"
  done
  ! su alice -c 'sudog allow alice' 2>/dev/null || fail "ran without a password"
  sudog allow alice >/dev/null; su alice -c 'sudog decline alice' >/dev/null || fail "did not run sudo itself"
  nopass_plain() { su plain -c 'sudo -k; sudo -n true' 2>/dev/null; }
  sudog add plain >/dev/null; sudog add plain >/dev/null || fail "second add"
  [ "$(id -nG plain)" = plain ] || fail "add changed groups"
  echo plain:secret | chpasswd 2>/dev/null
  ! nopass_plain || fail "add gave passwordless sudo"
  su plain -c 'sudo -k; sudo -S true < /tmp/pw' 2>/dev/null || fail "no password sudo after add"
  sudog allow plain >/dev/null; nopass_plain || fail "allow does not override add"
  sed -i 's/NOTAFTER=[0-9]*Z/NOTAFTER=20200101000000Z/' /etc/sudoers.d/zz-sudog-nopass-$(id -u plain)
  ! nopass_plain && full plain || fail "expiry after add"
  sudog allow plain >/dev/null; sudog decline plain >/dev/null
  ! nopass_plain && full plain || fail "decline after add"
  sudog allow plain >/dev/null
  ! out=$(su plain -c 'sudog remove plain' 2>&1) || fail "removed yourself"
  [[ $out == *"cannot remove yourself"* ]] && nopass_plain || fail "remove yourself: $out"
  sudog remove plain >/dev/null; sudog remove plain >/dev/null || fail "second remove"
  ! full plain && ! nopass_plain || fail "sudo after remove"
  sudog allow alice >/dev/null
  ! out=$(sudog remove alice 2>&1) || fail "remove ignored the group"
  [[ $out == *"through a group"* && " $(id -nG alice) " == *" $group "* ]] && ! nopass || fail "group member: $out"
  sudog allow alice >/dev/null; mv $file /etc/sudoers.d/zz-sudoguard-$(id -u alice)
  [[ $(sudog status alice) == *"is on for alice"* ]] || fail "old grant not in status"
  mv $file /etc/sudoers.d/zz-sudoguard-$(id -u alice); sudog decline alice >/dev/null
  ! nopass || fail "old grant survives decline"
  echo 'ALL:x:4242:4242::/:/bin/sh' >> /etc/passwd
  ! out=$(sudog add ALL 2>&1) || fail "added ALL"
  [[ $out == *"safely"* ]] || fail "ALL: $out"
  [ -z "$(ls /etc/sudoers.d | grep sudog)" ] || fail "leftover files"
  # Fake curl: checks the URL and hands over the mounted binary.
  mkdir /fake; printf '#!/bin/sh\ncase $2 in */sudog-linux-amd64) cp /usr/bin/sudog "$4";; *) exit 22;; esac\n' > /fake/curl
  chmod 755 /fake /fake/curl
  sudog add plain >/dev/null; sudog allow plain >/dev/null
  su plain -c 'PATH=/fake:$PATH sh' < /install.sh || fail "install.sh"
  [ "$(stat -c '%U %a' /usr/local/bin/sudog)" = "root 755" ] && [ "$(sha256sum < /usr/bin/sudog)" = "$(sha256sum < /usr/local/bin/sudog)" ] || fail "installed file"
  printf '#!/bin/sh\nexit 22\n' > /fake/curl; rm /usr/local/bin/sudog
  ! PATH=/fake:$PATH sh < /install.sh || fail "failed download ignored"
  [ ! -e /usr/local/bin/sudog ] || fail "installed a failed download"
  visudo -c >/dev/null || fail "sudoers invalid"
  echo PASS
}
pids=()
for image in debian:12 debian:13 ubuntu:22.04 ubuntu:24.04 ubuntu:26.04 fedora:latest rockylinux:9; do
  timeout 300 podman run --rm -v "$PWD/dist/sudog-linux-amd64:/usr/bin/sudog:ro,z" -v "$PWD/install.sh:/install.sh:ro,z" "docker.io/library/$image" \
    bash -c "$(declare -f inner); inner" > >(sed "s/^/[$image] /") 2>&1 &
  pids+=($!)
done
rc=0
for p in "${pids[@]}"; do wait "$p" || rc=1; done
exit $rc
