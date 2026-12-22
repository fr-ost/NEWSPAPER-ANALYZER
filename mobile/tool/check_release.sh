#!/usr/bin/env bash
# Checks a finished APK, or an app bundle for Google Play (.aab), before
# anybody gets it. Prints every point and ends with a non-zero exit code if one
# of them fails.
#
#   check_release.sh app-release.apk CERT_SHA256 [a|b]
#   check_release.sh app-release.aab CERT_SHA256 [a|b]
#
# CERT_SHA256  fingerprint of the signing certificate, hex, colons allowed.
#              It is public and may stand in the workflow file. "trial" for a
#              build without the app's own key, which must then carry the
#              debug key and the name ....trial, and is for nobody else.
# a            build without Firebase (default); Data safety variant A
# b            build with Firebase Cloud Messaging; Data safety variant B
#
# ABIS         processor types that must be inside, and no others (environment,
#              default "arm64-v8a armeabi-v7a", in a bundle also x86_64).
# VERSION      the version it must carry (environment, default the one in
#              pubspec.yaml, such as "1.0.0+1").
#
# Needs ANDROID_HOME with build-tools, python3 and unzip.
#
# Searches read from variables (<<<), not from pipes: with pipefail, "grep -q"
# at the end of a pipe closes it early and turns a hit into a miss.
set -uo pipefail

usage="usage: check_release.sh APK|AAB CERT_SHA256 [a|b]"
file=${1:?$usage}
want=$(tr -d ': ' <<<"${2:?$usage}" | tr 'A-F' 'a-f')
variant=${3:-a}
tools=$(ls -d "${ANDROID_HOME:?set ANDROID_HOME}"/build-tools/* | sort -V | tail -1)
repo=$(cd "$(dirname "$0")/../.." && pwd)
code=net.shahriarahmed.bcsdailynews
package=$code
version=${VERSION:-$(sed -n 's/^version: *//p' "$repo/mobile/pubspec.yaml")}
if [ "$want" = trial ]; then
  package=$code.trial
  version=${version/+/-trial+}
fi
bad=0
fail() { echo "FAIL  $*"; bad=1; }
ok() { echo "ok    $*"; }

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
unzip -q -o "$file" -d "$dir/in"
top=$dir/in apk=$file abis="arm64-v8a armeabi-v7a" jar=
# A bundle holds the same in a folder "base", with the manifest in protobuf
# form. aapt2 reads that too, once it is packed as in an APK.
if [ -f "$top/BundleConfig.pb" ]; then
  top=$dir/in/base apk=$dir/manifest.apk abis+=" x86_64"
  python3 -I -m zipfile -c "$apk" "$top/manifest/AndroidManifest.xml" "$top/resources.pb"
  # It is signed as a jar only, which is all that Android 6 looks at.
  jar="--min-sdk-version 23 --max-sdk-version 23"
fi

badging=$("$tools/aapt2" dump badging "$apk") || { echo "FAIL  not a readable APK or bundle"; exit 1; }
manifest=$("$tools/aapt2" dump xmltree --file AndroidManifest.xml "$apk") || { echo "FAIL  no manifest"; exit 1; }
permissions=$("$tools/aapt2" dump permissions "$apk")

# 1. The right key, and never the debug key.
# shellcheck disable=SC2086
if certs=$("$tools/apksigner" verify --print-certs $jar "$file" 2>/dev/null); then
  got=$(sed -n 's/.*certificate SHA-256 digest: *//p' <<<"$certs")
  if [ "$want" = trial ]; then
    if grep -q 'CN=Android Debug' <<<"$certs"; then ok "a trial build, with the debug key"; else fail "a trial build with a key of its own"; fi
  elif grep -q 'CN=Android Debug' <<<"$certs"; then
    fail "signed with the Android debug key"
  elif [ "$got" != "$want" ]; then
    fail "signed with another key: $got"
  else
    ok "signing certificate"
  fi
else
  fail "the signature does not verify"
fi

# 2. Name, version, target, not debuggable.
got=$(sed -n "s/^package: name='\([^']*\)' versionCode='\([^']*\)' versionName='\([^']*\)'.*/\1 \3+\2/p" <<<"$badging")
if [ "$got" = "$package $version" ]; then ok "name and version"; else fail "it is $got, not $package $version"; fi
if grep -q "^targetSdkVersion:'36'" <<<"$badging"; then ok "target API 36"; else fail "target API is not 36"; fi
if grep -q '^application-debuggable' <<<"$badging"; then fail "it is debuggable"; else ok "not debuggable"; fi
if grep -qE ':testOnly\(0x[0-9a-f]+\)=true' <<<"$manifest"; then fail "marked testOnly: phones install it only by cable"; fi

# 3. Exactly the permissions the privacy policy names. Without one of them the
# morning's notice stays away, and nobody sees why.
allowed="android.permission.INTERNET
android.permission.ACCESS_NETWORK_STATE
android.permission.POST_NOTIFICATIONS
android.permission.RECEIVE_BOOT_COMPLETED
android.permission.SCHEDULE_EXACT_ALARM
android.permission.VIBRATE
android.permission.WAKE_LOCK
$package.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION"
[ "$variant" = b ] && allowed+=$'\ncom.google.android.c2dm.permission.RECEIVE'
# What follows a name, such as maxSdkVersion, is kept: a permission asked for on
# some phones only is not the one that is allowed.
asked=$(sed -n "s/^uses-permission[^:]*: name='\([^']*\)'/\1/p" <<<"$permissions" | sort -u)
extra=$(grep -vxF "$allowed" <<<"$asked")
missing=$(grep -vxF "$asked" <<<"$allowed")
[ -z "$extra" ] || fail "permissions the policy does not name: $(tr '\n' ' ' <<<"$extra")"
[ -z "$missing" ] || fail "permissions the app needs are missing: $(tr '\n' ' ' <<<"$missing")"
[ -n "$extra$missing" ] || ok "permissions"

# 4. Only the launcher screen is open to other apps without a permission.
open=$(python3 -I -c '
import re, sys
kinds = {"activity", "activity-alias", "service", "receiver", "provider"}
item, out = None, []
def close():
    if item and item["exported"] and not item["permission"]:
        out.append(item["name"])
for line in sys.stdin:
    m = re.match(r"(\s*)E: (\S+)", line)
    if m:
        depth = len(m[1])
        if item and depth <= item["depth"]:
            close()
            item = None
        if m[2] in kinds:
            item = {"depth": depth, "name": "?", "exported": False, "permission": False}
        continue
    a = item and re.match(r"(\s*)A: \S*?:(name|exported|permission)\(0x[0-9a-f]+\)=(.*)", line)
    if a and len(a[1]) == item["depth"] + 2:
        if a[2] == "name":
            item["name"] = a[3].split("\"")[1]
        elif a[2] == "exported":
            item["exported"] = a[3].startswith("true")
        else:
            item["permission"] = True
close()
print(" ".join(sorted(set(out))))' <<<"$manifest")
if [ "$open" = "$code.MainActivity" ]; then ok "exported components"; else fail "open to every app: $open"; fi

# 5. No secret inside, and no file that holds the key.
secrets='BEGIN (RSA |EC |OPENSSH |ENCRYPTED )?PRIVATE KEY-----[^-]{40}|"private_key_id"|[0-9]{8,10}:AA[A-Za-z0-9_-]{33}|gh[pousr]_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{50}|sk-(ant|proj|svcacct|admin)-[A-Za-z0-9_-]{20}|t\.me/[A-Za-z0-9_]+\?start=[A-Za-z0-9]'
# Gemini's keys look like Firebase's, which is public and has to be inside.
[ "$variant" = b ] || secrets+='|AIza[A-Za-z0-9_-]{35}'
# Files as a whole (-z): a key's letters begin on the line after BEGIN.
hits=$(grep -rlazE "$secrets" "$dir/in"; find "$dir/in" -name '*.p12' -o -name '*.jks' -o -name '*.keystore' -o -name 'key.properties')
if [ -z "$hits" ]; then ok "no secret found"; else fail "looks like a secret or an invite link in: $(sed "s|$dir/in/||" <<<"$hits" | tr '\n' ' ')"; fi

# 6. Firebase only in the build that declares it, and asleep until switched on.
if grep -q 'com.google.firebase' <<<"$manifest"; then
  auto=$(grep -A1 'firebase_messaging_auto_init_enabled' <<<"$manifest")
  if [ "$variant" != b ]; then
    fail "Firebase is inside, but this build is declared without it"
  elif grep -q '=false' <<<"$auto"; then
    ok "Firebase waits for the reader"
  else
    fail "Firebase registers the phone by itself: firebase_messaging_auto_init_enabled is not false"
  fi
elif [ "$variant" = b ]; then
  fail "no Firebase in a build declared with it"
else
  ok "no Firebase"
fi

# 7. Every processor type complete, or the app installs and crashes there.
abis=${ABIS:-$abis}
have=$(cd "$top/lib" 2>/dev/null && ls | sort | tr '\n' ' ' | sed 's/ $//')
if [ "$have" = "$abis" ]; then ok "processor types: $have"; else fail "processor types are $have, not $abis"; fi
for abi in $have; do
  for need in libflutter.so libapp.so; do
    [ -f "$top/lib/$abi/$need" ] || fail "$abi has no $need"
  done
done
# A phone with pages of 16 KB loads only libraries made for them. zipalign looks
# at where a library lies in the APK, not at how it was made, and passes every
# compressed one, so that is read from the library itself. In a bundle,
# BundleConfig.pb tells Google Play how to lay them: uncompress_native_libraries
# { enabled: true, alignment: PAGE_ALIGNMENT_16K }.
if ! small=$(python3 -I -c '
import pathlib, re, struct, sys
top = pathlib.Path(sys.argv[1])
small = []
for lib in sorted(top.glob("lib/*64*/*.so")):
    elf = lib.read_bytes()
    table, = struct.unpack_from("<Q", elf, 32)
    size, count = struct.unpack_from("<HH", elf, 54)
    parts = [struct.unpack_from("<I44xQ", elf, table + n * size) for n in range(count)]
    if any(kind == 1 and align < 0x4000 for kind, align in parts):
        small.append(f"{lib.parent.name}/{lib.name}")
config = top.parent / "BundleConfig.pb"
if config.exists() and not re.search(rb"\x12.\x08\x01\x10\x02", config.read_bytes(), re.S):
    small.append(config.name)
sys.exit(" ".join(small) or None)' "$top" 2>&1); then
  fail "made for pages smaller than 16 KB: $small"
elif [ "$apk" = "$file" ] && ! "$tools/zipalign" -c -P 16 4 "$file" >/dev/null; then
  fail "not aligned for 16 KB pages"
else
  ok "alignment for 16 KB pages"
fi

# 8. No bare web page inside the app.
if grep -q 'WebViewActivity' <<<"$manifest"; then fail "url_launcher's WebViewActivity is inside"; else ok "no WebViewActivity"; fi

# 9. It reads the real feed, not a test's, and only over HTTPS.
if grep -q 'networkSecurityConfig' <<<"$manifest"; then
  fail "network rules of its own, which may allow plain HTTP or more certificates"
elif grep -q 'usesCleartextTraffic([^)]*)=false' <<<"$manifest"; then
  ok "no plain HTTP"
else
  fail "plain HTTP is allowed"
fi
for abi in $have; do
  if ! grep -qa 'https://raw.githubusercontent.com/fr-ost/newspaper-analyzer/main/feed/v1/' "$top/lib/$abi/libapp.so"; then
    fail "$abi: the feed's address is missing"
  elif grep -qaE 'https?://(10\.0\.2\.2|localhost|127\.0\.0\.1|192\.168\.)' "$top/lib/$abi/libapp.so"; then
    fail "$abi: reads a feed on somebody's own computer"
  else
    ok "$abi reads the public feed"
  fi
done

# 10. The bundled editions are whole, and the ones their list names. With the
# published feed at hand, they are also the same as there.
seed=$(python3 -I -c '
import hashlib, json, sys
seed = json.load(open(sys.argv[1], encoding="utf-8"))
texts = {json.loads(t)["key"]: hashlib.sha256(t.encode()).hexdigest()[:16] for t in seed["editions"]}
def hashes(index):
    return {e["key"]: e.get("hash") for e in index["editions"]}
if hashes(seed["index"]) != texts or len(texts) < 7:
    sys.exit("the bundled list and the bundled editions differ")
try:
    feed = hashes(json.load(open(sys.argv[2], encoding="utf-8")))
except FileNotFoundError:
    feed = None
other = [k for k, h in texts.items() if feed is not None and feed.get(k) != h]
if other:
    sys.exit("bundled editions differ from the published feed: " + " ".join(other))
print(len(texts), "editions,", min(texts), "to", max(texts) + ("" if feed is not None else ", not compared with the feed, which is not here"))
' "$top/assets/flutter_assets/assets/seed/editions.json" "$repo/feed/v1/index.json" 2>&1) && ok "bundled editions: $seed" || fail "$seed"

exit $bad
