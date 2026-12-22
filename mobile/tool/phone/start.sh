#!/usr/bin/env bash
# Starts an Android phone without a screen on a GitHub runner and waits until
# it is ready. Made like a small, ordinary phone: 720 x 1600, 2 GB of memory.
# From Android 16 on it has 4 GB: with less, Android's own services alone fill
# it, and whatever is on the screen gets ended.
#
#   start.sh "system-images;android-36;google_apis;x86_64"
set -euo pipefail

image=${1:?usage: start.sh IMAGE}
api=${image#*;android-}
api=${api%%[.;]*}
bin=$ANDROID_HOME/cmdline-tools/latest/bin
export ANDROID_AVD_HOME=${ANDROID_AVD_HOME:-$HOME/.android/avd}
mkdir -p "$ANDROID_AVD_HOME"

# The runner's processor can run it at full speed, once we may use that part.
echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' | sudo tee /etc/udev/rules.d/99-kvm4all.rules > /dev/null
sudo udevadm control --reload-rules
sudo udevadm trigger --name-match=kvm

(yes || true) | "$bin/sdkmanager" emulator platform-tools "$image" > /dev/null
echo no | "$bin/avdmanager" create avd --force -n phone -k "$image" > /dev/null
cat >> "$ANDROID_AVD_HOME/phone.avd/config.ini" <<CONFIG
hw.lcd.width=720
hw.lcd.height=1600
hw.lcd.density=320
hw.ramSize=$((api < 36 ? 2048 : 4096))
hw.cpu.ncore=4
hw.keyboard=yes
hw.mainKeys=no
disk.dataPartition.size=4G
CONFIG

nohup "$ANDROID_HOME/emulator/emulator" -avd phone -no-window -gpu swiftshader_indirect -noaudio -no-boot-anim \
  -no-snapshot -camera-back none -camera-front none > "$RUNNER_TEMP/emulator.log" 2>&1 &

echo "$ANDROID_HOME/platform-tools" >> "$GITHUB_PATH"
adb=$ANDROID_HOME/platform-tools/adb
# Ready is a phone whose system has been the same for twenty seconds: the
# newest ones may start theirs a second time.
steady=0 system=
for _ in $(seq 180); do
  now=
  if [ "$("$adb" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] && "$adb" shell service check package 2>/dev/null | grep -q ': found'; then
    now=$("$adb" shell pidof system_server 2>/dev/null | tr -d '\r') || true
  fi
  if [ -n "$now" ] && [ "$now" = "$system" ]; then steady=$((steady + 1)); else steady=0; fi
  if [ -n "$system" ] && [ "$now" != "$system" ]; then echo "The system started again."; fi
  system=$now
  if [ "$steady" = 10 ]; then
    "$adb" shell getprop ro.build.version.release
    exit 0
  fi
  sleep 2
done
echo "::error::The phone did not start."
tail -50 "$RUNNER_TEMP/emulator.log"
exit 1
