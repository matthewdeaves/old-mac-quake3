#!/usr/bin/env bash
# plist-string.sh - read and set a top-level <string> value in an XML Info.plist with awk, so
# make-app.sh and make-dmg.sh run on a Linux controller (the Jenkins container has no
# /usr/libexec/PlistBuddy) as well as on a Mac. Source it.
#
#   plist_get KEY FILE          print the string under <key>KEY</key>
#   plist_set KEY VALUE FILE    replace it (via a temp file in the same directory)
#
# Only the XML form is handled (scripts/bundle/Info.plist is XML); a binary plist, a missing
# key or a non-string value is a failure, never a silent no-op.

plist_get() {
  local key="$1" file="$2" out
  out="$(awk -v k="<key>$1</key>" '
    $0 ~ k { getline; if (match($0, /<string>.*<\/string>/)) { s = substr($0, RSTART + 8, RLENGTH - 17); print s; found = 1 } exit }
    END { exit found ? 0 : 1 }' "$file")" || return 1
  printf '%s\n' "$out"
}

plist_set() {
  local key="$1" value="$2" file="$3" tmp
  plist_get "$key" "$file" >/dev/null || { echo "plist_set: no string value for $key in $file" >&2; return 1; }
  tmp="$file.tmp.$$"
  awk -v k="<key>$key</key>" -v v="$value" '
    set { sub(/<string>.*<\/string>/, "<string>" v "</string>"); set = 0 }
    index($0, k) { set = 1 }
    { print }' "$file" > "$tmp" && mv "$tmp" "$file" || { rm -f "$tmp"; return 1; }
  [ "$(plist_get "$key" "$file")" = "$value" ] || { echo "plist_set: $key did not take in $file" >&2; return 1; }
}
