#!/usr/bin/env bash
# Starts Android in a container (redroid) on one of GitHub's ARM machines and
# waits until it is ready. Google has no emulator for them, but only there does
# the app's code for phones run on a processor like theirs. A container has no
# clock of its own and can't be restarted, so the tour leaves out what needs
# that. The image is named by its digest: always the same one.
#
#   start-arm.sh redroid/redroid:14.0.0_64only-latest@sha256:...
set -euo pipefail

image=${1:?usage: start-arm.sh IMAGE}
mkdir -p "$RUNNER_TEMP/phone"

sudo apt-get update -qq
sudo apt-get install -y -qq adb > /dev/null
binder() { sudo modprobe binder_linux devices=binder,hwbinder,vndbinder; }
# A newer kernel brings the module along, an older one keeps it in a package.
binder 2> /dev/null || { sudo apt-get install -y -qq "linux-modules-extra-$(uname -r)" > /dev/null; binder; }

# The same addresses as on an emulator: this machine is 10.0.2.2.
docker network create --subnet 10.0.2.0/24 --gateway 10.0.2.2 phone > /dev/null
docker run -d --name phone --privileged --network phone --ip 10.0.2.15 "$image" \
  androidboot.redroid_width=720 androidboot.redroid_height=1600 androidboot.redroid_dpi=320 \
  androidboot.redroid_fps=30 androidboot.redroid_gpu_mode=guest androidboot.use_memfd=true \
  androidboot.redroid_net_ndns=2 androidboot.redroid_net_dns1=8.8.8.8 androidboot.redroid_net_dns2=1.1.1.1 > /dev/null

for _ in $(seq 90); do
  adb connect 10.0.2.15:5555 > /dev/null 2>&1 || true
  if [ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] && adb shell service check package | grep -q ': found'; then
    echo "Android $(adb shell getprop ro.build.version.release | tr -d '\r') is ready on $(uname -m), $(lscpu | sed -n 's/^ *Model name: *//p' | head -1)"
    exit 0
  fi
  sleep 2
done
docker logs phone > "$RUNNER_TEMP/phone/container.txt" 2>&1 || true
echo "::error::The phone did not start."
exit 1
