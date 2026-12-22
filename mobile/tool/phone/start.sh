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

echo "$ANDROID_HOME/platform-tools" >> "$GITHUB_PATH"
adb=$ANDROID_HOME/platform-tools/adb

# Starts the phone with one way of drawing its screen ($1). Ready is a phone
# whose system has been the same for twenty seconds; one whose system has
# ended twice by then won't get better.
start() {
  nohup "$ANDROID_HOME/emulator/emulator" -avd phone -no-window -gpu "$1" -noaudio -no-boot-anim \
    -no-snapshot -wipe-data -camera-back none -camera-front none > "$RUNNER_TEMP/emulator.log" 2>&1 &
  local phone=$! steady=0 ended=0 system='' now
  for _ in $(seq 150); do
    now=
    if [ "$("$adb" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] && "$adb" shell service check package 2>/dev/null | grep -q ': found'; then
      now=$("$adb" shell pidof system_server 2>/dev/null | tr -d '\r') || true
    fi
    if [ -n "$now" ] && [ "$now" = "$system" ]; then steady=$((steady + 1)); else steady=0; fi
    if [ -n "$system" ] && [ "$now" != "$system" ]; then ended=$((ended + 1)); fi
    system=$now
    if [ "$steady" = 10 ]; then return 0; fi
    if [ "$ended" = 2 ] || ! kill -0 "$phone" 2>/dev/null; then break; fi
    sleep 2
  done
  echo "Drawn by $1 the phone didn't become ready; its system ended $ended times."
  timeout 20 "$adb" logcat -d -b crash 2>/dev/null | grep -m 3 -i "abort message\|FATAL" || true
  tail -20 "$RUNNER_TEMP/emulator.log"
  timeout 20 "$adb" emu kill > /dev/null 2>&1 || true
  sleep 5
  kill -9 "$phone" 2>/dev/null || true
  return 1
}

# Android 17's display service ends itself with the usual software drawing: it
# measures how dark the ground under the bar for gestures is, and that needs
# something which only some ways of drawing have.
modes=(swiftshader_indirect)
if [ "$api" -ge 37 ]; then modes=(lavapipe swangle swiftshader_indirect); fi
for mode in "${modes[@]}"; do
  if start "$mode"; then
    echo "Android $("$adb" shell getprop ro.build.version.release | tr -d '\r'), drawn by $mode"
    exit 0
  fi
done
echo "::error::The phone did not start."
exit 1
