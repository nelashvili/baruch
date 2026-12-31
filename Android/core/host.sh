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
    after phone_library.blood '    w.keep(call)' 'w.trap_at_save(call)'
    after phone_news.blood 'priv fn Phone.lines(' 'for line in p.sessions[p.sessions.len() - 1].lines { p.world.trap_at("TELL", line.text) }'
    after phone_call.blood 'pub fn Session.begin(' 'w.trap_at("BEGIN", start.background)'
    after phone_call.blood 'pub fn Session.hear(' 'w.trap_at("HEAR", heard.text)'
    after phone_call.blood 'pub fn Session.release(' 'if s.line(n) is .Some(l) { w.trap_at("RELEASE", l.text) }'
    after phone_steps.blood 'priv fn Phone.do_command(' 'p.world.trap_at("COMMAND", "${c.text ?? ""} ${c.name ?? ""}")'
    after phone_steps.blood 'priv fn Phone.reply(' 'p.world.trap_at("REPLY", baruch_core.text.text_of(json))'
    after phone_library.blood 'pub fn World.load(' 'w.trap_at("READ", baruch_core.text.text_of(file))'
    # For PhoneRandomTrapTest: <file> <start of a line> <the most tries that stop there>
    while read -r file most line; do after "$file" "$line" "w.trap_by_chance(\"$line\", $most)"; done <<'END'
phone_call.blood 2 pub fn Session.begin(
phone_call.blood 2 pub fn Session.hear(
phone_call.blood 4 pub fn Session.start_notes(
phone_call.blood 4 pub fn Session.settings_changed(
phone_call.blood 4 pub fn Session.stop(
phone_call.blood 4 pub fn Session.write_final(
phone_call.blood 4 pub fn Session.keep_up(
phone_call.blood 4 pub fn Session.save(
phone_call.blood 4 pub fn Session.release(
phone_call.blood 4 pub fn Session.hand_on(
phone_care.blood 4 priv fn Session.take_in(
phone_jargon.blood 4 pub fn Session.check_jargon(
phone_jargon.blood 4 pub fn Session.jargon_came(
phone_library.blood 4 pub fn World.save(
phone_library.blood 4 pub fn World.final_came(
phone_library.blood 4 pub fn World.final_failed(
phone_library.blood 4 pub fn World.keep_translations(
phone_names.blood 4 pub fn Session.listen_for_names(
phone_names.blood 4 pub fn Session.named(
phone_notes.blood 4 pub fn Session.note(
phone_notes.blood 4 pub fn Session.tell_flow(
phone_notes.blood 4 priv fn Session.ask_final(
phone_private.blood 4 pub fn Session.make_private(
phone_private.blood 4 pub fn World.write_privately(
phone_private.blood 4 pub fn Session.private_came(
phone_private.blood 4 pub fn World.tell_private_notes(
phone_requests.blood 4 pub fn Session.send(
phone_requests.blood 4 pub fn Session.failed(
phone_requests.blood 4 priv fn Session.came(
phone_steps.blood 4 priv fn Session.of_saved(
phone_translation.blood 4 pub fn Session.tell_translations(
phone_translation.blood 4 pub fn Session.finish_translating(
END
fi
BLOOD_PACKAGE=$part "$core/build.sh" package mac-phone
clang -O1 -Wall -Wextra -Werror -dynamiclib -I"$out" -I"$java/include" -I"$java/include/darwin" -I"$core/build/mac-phone" phone.c "$core/build/mac-phone/libbaruch_core.a" -o "$out/libbaruch-phone.dylib"
rm -r "$core/build/mac-phone"
