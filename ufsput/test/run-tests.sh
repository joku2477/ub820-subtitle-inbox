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
U="$Q $here/ufsput"
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1 (got $2, want $3)"; fail=1; fi; }

$U ls >/dev/null;                                    check "ls without ub820"      $? 0
$U "$in" "Test movie.srt" >/dev/null;               check "old put"               $? 0
cmp -s "$in" "$usb/ub820/Test movie.srt";             check "content equal"         $? 0
$U put "$in" "Test movie.srt" >/dev/null;           check "overwrite"             $? 0
[ ! -e "$usb/ub820/Test movie.srt.new" ];             check "no temp left"          $? 0
$U put "$in" "Series/The Office/s01e01.srt" >/dev/null; check "put creates folders" $? 0
[ -f "$usb/ub820/Series/The Office/s01e01.srt" ];     check "file in subfolder"     $? 0
out=$($U ls); echo "$out" | grep -q "^d	Series$";      check "ls shows folder"       $? 0
echo "$out" | grep -q "^f	$(wc -c < "$in")	Test movie.srt$"; check "ls shows file+size" $? 0
$U ls "Series/The Office" | grep -q "s01e01.srt";     check "ls subfolder"          $? 0
$U ls Nope 2>/dev/null;                              check "ls missing folder"     $? 9
for bad in "../evil.srt" "a/../b.srt" "/abs.srt" "a//b.srt" "./x.srt" 'a\b.srt' "x:y.srt" " lead.srt" "Movies./a.srt"; do
  $U put "$in" "$bad" 2>/dev/null; check "reject '$bad'" $? 2
done
$U put "$in" "x.exe" 2>/dev/null;                    check "reject extension"      $? 2
$U put /nonexistent a.srt 2>/dev/null;               check "missing source"        $? 3
$U mkdir Movies >/dev/null;                          check "mkdir"                 $? 0
$U mkdir Movies >/dev/null;                          check "mkdir again is fine"   $? 0
$U mv "Test movie.srt" "Movies/Test movie.srt" >/dev/null; check "mv into folder" $? 0
[ -f "$usb/ub820/Movies/Test movie.srt" ] && [ ! -e "$usb/ub820/Test movie.srt" ]; check "moved" $? 0
$U put "$in" "dup.srt" >/dev/null
$U mv dup.srt "Movies/Test movie.srt" 2>/dev/null;   check "mv never overwrites"   $? 10
FAKE_NO_XDIR_RENAME=1 qemu-arm -L /usr/arm-linux-gnueabihf -E LD_LIBRARY_PATH=$here/build/fake -E FAKEUSB=$usb -E FAKE_NO_XDIR_RENAME=1 $here/ufsput mv dup.srt "Series/dup.srt" >/dev/null
                                                     check "mv copy fallback"      $? 0
cmp -s "$in" "$usb/ub820/Series/dup.srt" && [ ! -e "$usb/ub820/dup.srt" ]; check "fallback moved intact" $? 0
$U mv Movies Films >/dev/null;                       check "rename folder"         $? 0
$U mv Films "Films/inner" 2>/dev/null;               check "folder not into itself" $? 2
$U rmdir Films 2>/dev/null;                          check "rmdir refuses non-empty" $? 11
$U rm "Films/Test movie.srt" >/dev/null;             check "rm"                    $? 0
$U rm "Films/Test movie.srt" 2>/dev/null;            check "rm missing"            $? 9
$U rmdir Films >/dev/null;                           check "rmdir empty"           $? 0
[ ! -e "$usb/ub820/Films" ];                         check "folder gone"           $? 0
$U rm Series 2>/dev/null;                            check "rm refuses folder"     $? 2
$U -d "Series/dup.srt" >/dev/null;                   check "old -d form"           $? 0
flock -x "$lockdir/usb_owner.lock" -c "$U ls 2>/dev/null"; check "lock busy"       $? 4

rm -rf "$usb" "$in"
exit $fail
