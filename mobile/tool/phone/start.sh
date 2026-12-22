#!/usr/bin/env bash
# Starts an Android phone without a screen on a GitHub runner and waits until
# it is ready. Made like a small, ordinary phone: 720 x 1600, 2 GB of memory.
#
#   start.sh "system-images;android-36;google_apis;x86_64"
set -euo pipefail

image=${1:?usage: start.sh IMAGE}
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
hw.ramSize=2048
hw.cpu.ncore=4
hw.keyboard=yes
hw.mainKeys=no
disk.dataPartition.size=4G
CONFIG

nohup "$ANDROID_HOME/emulator/emulator" -avd phone -no-window -gpu swiftshader_indirect -noaudio -no-boot-anim \
  -no-snapshot -camera-back none -camera-front none > "$RUNNER_TEMP/emulator.log" 2>&1 &

echo "$ANDROID_HOME/platform-tools" >> "$GITHUB_PATH"
adb=$ANDROID_HOME/platform-tools/adb
for _ in $(seq 150); do
  if [ "$("$adb" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ]; then
    "$adb" shell getprop ro.build.version.release
    exit 0
  fi
  sleep 2
done
echo "::error::The phone did not start."
tail -50 "$RUNNER_TEMP/emulator.log"
exit 1
