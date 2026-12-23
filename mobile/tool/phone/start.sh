#!/usr/bin/env bash
# Starts an Android phone without a screen on a GitHub runner and waits until
# it is ready. Made like a small, ordinary phone: 720 x 1600, 2 GB of memory.
# From Android 16 on it has 4 GB: with less, Android's own services alone fill
# it, and whatever is on the screen gets ended.
#
#   start.sh "system-images;android-36;google_apis;x86_64"
#
# Called again, it ends the phone that is running and starts a new one.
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

adb=$ANDROID_HOME/platform-tools/adb
stop() {
  timeout 20 "$adb" emu kill > /dev/null 2>&1 || true
  sleep 5
  pkill -9 -f -- '-avd phone' || true
}
if pgrep -f -- '-avd phone' > /dev/null; then stop; fi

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

# Starts the phone, with the emulator's options given. Ready is a phone whose
# system has been the same for twenty seconds; one whose system has ended twice
# by then won't get better, and what it wrote down is kept.
mkdir -p "$RUNNER_TEMP/phone"
shopt -s nullglob
logs=("$RUNNER_TEMP"/phone/emulator-*.log)
tries=${#logs[@]}
start() {
  tries=$((tries + 1))
  local log=$RUNNER_TEMP/phone/emulator-$tries.log
  nohup "$ANDROID_HOME/emulator/emulator" -avd phone -no-window -gpu swiftshader_indirect -noaudio -no-boot-anim \
    -no-snapshot -wipe-data -camera-back none -camera-front none "$@" > "$log" 2>&1 &
  local phone=$! steady=0 ended=0 system='' now
  for _ in $(seq 150); do
    now=
    if [ "$("$adb" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] && "$adb" shell service check package 2>/dev/null | grep -q ': found'; then
      now=$("$adb" shell pidof system_server 2>/dev/null | tr -d '\r') || true
    fi
    if [ -n "$now" ] && [ "$now" = "$system" ]; then steady=$((steady + 1)); else steady=0; fi
    if [ -n "$system" ] && [ "$now" != "$system" ]; then ended=$((ended + 1)); fi
    system=$now
    if [ "$steady" = 10 ]; then
      echo "Android $("$adb" shell getprop ro.build.version.release | tr -d '\r') is ready${*:+ with $*}"
      exit 0
    fi
    if [ "$ended" = 2 ] || ! kill -0 "$phone" 2>/dev/null; then break; fi
    sleep 2
  done
  echo "The phone didn't become ready${*:+ with $*}; its system ended $ended times."
  timeout 20 "$adb" logcat -d -b crash > "$RUNNER_TEMP/phone/crash-$tries.txt" 2>/dev/null || true
  grep -m 3 -i "abort message\|FATAL" "$RUNNER_TEMP/phone/crash-$tries.txt" || true
  tail -20 "$log"
  stop
}

if [ "$api" -ge 37 ]; then
  # Android 17 measures how dark the ground under the bar for gestures is. Its
  # display service ends itself if the emulator doesn't offer the way it reads
  # the screen, and without a graphics card the emulator offers that only when
  # told to. If that doesn't do either, the phone gets no such bar.
  start -feature GLDirectMem,HasSharedSlotsHostMemoryAllocator
  sed -i 's/^hw.mainKeys=no$/hw.mainKeys=yes/' "$ANDROID_AVD_HOME/phone.avd/config.ini"
fi
start
echo "::error::The phone did not start."
exit 1
