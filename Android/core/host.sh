#!/bin/bash
# Builds the core and phone.c for the Mac, so that the unit tests run the real ones: core/build/phone-test/libbaruch-phone.dylib.
#   host.sh          with the traps of core/traps/phone_traps.blood in it
#   host.sh plain    as it ships
set -euo pipefail
cd "$(dirname "$0")"
core=$(cd ../../core && pwd)
out=$core/build/phone-test
java=${JAVA_HOME:-$(/usr/libexec/java_home)}
part=$(mktemp -d)
trap 'rm -rf "$part"' EXIT
mkdir -p "$out" "$part/src"
cp "$core/blood/package.blood" "$core/blood/package.lock" "$part"
cp "$core"/blood/src/*.blood "$part/src"
rm "$part"/src/*_tests.blood
if [ "${1:-}" != plain ]; then
    cp "$core/traps/phone_traps.blood" "$part/src"
    # after <file> <start of a line> <what comes after it>
    after() {
        FROM=$2 WHAT=$3 perl -i -pe 'if (index($_, $ENV{FROM}) == 0) { $_ .= "    $ENV{WHAT}\n"; $done++ } END { exit($done == 1 ? 0 : 1) }' "$part/src/$1" ||
            { echo "There is no place for the trap in $1: $2" >&2; exit 1; }
    }
    after phone_requests.blood 'priv fn Session.came(' 'if what is .Replied(r) { w.trap_if(r.text) }'
    after phone_notes.blood 'pub fn Session.wrote(' 'w.trap_if(text)'
    after phone_library.blood '    w.keep(call)' 'for line in call.transcript { if !baruch_core.text.contains(line.text, "TELL") { w.trap_if(line.text) } }'
    after phone_news.blood 'priv fn Phone.lines(' 'for line in p.sessions[p.sessions.len() - 1].lines { if baruch_core.text.contains(line.text, "TELL") { p.world.trap_if(line.text) } }'
fi
BLOOD_PACKAGE=$part "$core/build.sh" package mac-phone
clang -O1 -Wall -Wextra -Werror -dynamiclib -I"$out" -I"$java/include" -I"$java/include/darwin" -I"$core/build/mac-phone" phone.c "$core/build/mac-phone/libbaruch_core.a" -o "$out/libbaruch-phone.dylib"
rm -r "$core/build/mac-phone"
