#!/bin/sh
# Emulated tests for ufsput: qemu-arm + a fake libufs backed by a temp folder.
set -u
here=$(cd "$(dirname "$0")/.." && pwd)
usb=$(mktemp -d)
lockdir=/tmp/.ub820/store
mkdir -p "$lockdir" && touch "$lockdir/usb_owner.lock"
in=$(mktemp)
printf '1\r\n00:00:01,000 --> 00:00:02,000\r\nHello\r\n' > "$in"
Q="qemu-arm -L /usr/arm-linux-gnueabihf -E LD_LIBRARY_PATH=$here/build/fake -E FAKEUSB=$usb"
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1 (got $2, want $3)"; fail=1; fi; }

$Q "$here/ufsput" "$in" "Test movie.srt" >/dev/null;           check "write"            $? 0
cmp -s "$in" "$usb/ub820/Test movie.srt";                        check "content equal"    $? 0
$Q "$here/ufsput" "$in" "Test movie.srt" >/dev/null;           check "overwrite"        $? 0
[ ! -e "$usb/ub820/Test movie.srt.new" ];                        check "no temp left"     $? 0
$Q "$here/ufsput" "$in" "../evil.srt" 2>/dev/null;              check "reject folder"    $? 2
$Q "$here/ufsput" "$in" "x.exe" 2>/dev/null;                    check "reject extension" $? 2
$Q "$here/ufsput" /nonexistent a.srt 2>/dev/null;               check "missing source"   $? 3
flock -x "$lockdir/usb_owner.lock" -c "$Q $here/ufsput $in b.srt 2>/dev/null"; check "lock busy" $? 4
$Q "$here/ufsput" -d "Test movie.srt" >/dev/null;               check "delete"           $? 0
[ ! -e "$usb/ub820/Test movie.srt" ];                            check "deleted"          $? 0

rm -rf "$usb" "$in"
exit $fail
