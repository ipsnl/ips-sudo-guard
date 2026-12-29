#!/bin/bash
# Tests the amd64 binary against real sudo in throwaway containers: ./build.sh && ./test.sh
cd "$(dirname "$0")" || exit 1
inner() {
  set -e
  fail() { echo "FAIL: $*"; exit 1; }
  { if command -v apt-get; then apt-get update && apt-get install -y sudo; else dnf install -y sudo util-linux; fi; } >/dev/null 2>&1
  group=$(getent group sudo >/dev/null && echo sudo || echo wheel)
  useradd -m alice; useradd -m plain; usermod -aG $group alice
  file=/etc/sudoers.d/zz-sudoguard-$(id -u alice)
  nopass() { su alice -c 'sudo -k; sudo -n true' 2>/dev/null; }
  ! nopass || fail "passwordless before allow"
  if sudo -V | grep -q sudo-rs; then
    ! out=$(sudoguard allow alice 2>&1) || fail "sudo-rs accepted"
    [[ $out == *update-alternatives* && -z $(ls /etc/sudoers.d | grep sudoguard) ]] || fail "sudo-rs: $out"
    update-alternatives --set sudo /usr/bin/sudo.ws >/dev/null
  fi
  sudoguard allow alice -d 4
  nopass || fail "not passwordless after allow"
  [ "$(stat -c %a $file)" = 440 ] || fail mode
  want=$(date -u -d '+4 hours' +%Y%m%d%H); grep -q "NOTAFTER=$want" $file || fail "expiry $(cat $file)"
  sudoguard allow alice
  want=$(date -u -d '+1 hour' +%Y%m%d%H); grep -q "NOTAFTER=$want" $file || fail "default expiry"
  sed -i 's/NOTAFTER=[0-9]*Z/NOTAFTER=20200101000000Z/' $file
  ! nopass || fail "still passwordless after expiry"
  sudo -n -l -U alice /bin/sh >/dev/null || fail "expiry removed sudo"
  sudoguard allow alice >/dev/null; sudoguard decline alice; sudoguard decline alice >/dev/null
  ! nopass || fail "passwordless after decline"
  sudo -n -l -U alice /bin/sh >/dev/null || fail "decline removed sudo"
  for bad in "allow plain" "allow nobody-here" "allow alice -d 0" "allow alice -d 9999999" "allow alice extra" "decline ../x" "bogus alice"; do
    ! sudoguard $bad >/dev/null 2>&1 || fail "accepted: $bad"
  done
  ! su alice -c 'sudoguard allow alice' 2>/dev/null || fail "ran without root"
  [ -z "$(ls /etc/sudoers.d | grep sudoguard)" ] || fail "leftover files"
  visudo -c >/dev/null || fail "sudoers invalid"
  echo PASS
}
pids=()
for image in debian:12 debian:13 ubuntu:22.04 ubuntu:24.04 ubuntu:26.04 fedora:latest rockylinux:9; do
  timeout 300 podman run --rm -v "$PWD/dist/sudoguard-linux-amd64:/usr/bin/sudoguard:ro,z" "docker.io/library/$image" \
    bash -c "$(declare -f inner); inner" > >(sed "s/^/[$image] /") 2>&1 &
  pids+=($!)
done
rc=0
for p in "${pids[@]}"; do wait "$p" || rc=1; done
exit $rc
