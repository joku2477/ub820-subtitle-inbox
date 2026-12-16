/* ufsput: copy one subtitle file from the player's RAM onto the USB stick,
 * into the folder ub820/ (a destination UB820 Helper itself allows writing to).
 *
 *   ufsput <source file in RAM> <name.srt|.sup|.txt>
 *   ufsput -d <name.srt|.sup|.txt>      remove ub820/<name> again
 *
 * Writes through the firmware's own libufs, the same way Helper's store does:
 * takes /tmp/.ub820/store/usb_owner.lock exclusively, writes <name>.new,
 * reads it back and compares, removes an existing <name>, renames .new -> name.
 * Only libufs is imported; file I/O on RAM files uses raw ARM EABI syscalls,
 * so the binary does not depend on the player's libc version.
 * Exit codes: 0 ok, 2 usage, 3 source, 4 lock busy/missing, 5 UFS_Init,
 * 6 write, 7 read-back differs, 8 rename. */
typedef unsigned int u32;
typedef unsigned long long u64;

extern int UFS_Init(void);
extern int UFS_Open(const char *path, u32 flags, u32 mode, u32 *handle);
extern int UFS_Read(u32 handle, void *buf, u64 size, u64 *done);
extern int UFS_Write(u32 handle, const void *buf, u64 size, u64 *done);
extern int UFS_Close(u32 handle);
extern int UFS_Rename(const char *from, const char *to);
extern int UFS_Unlink(const char *path);
extern int UFS_MkDir(const char *path, u32 mode);

#define U_RDONLY 0u
#define U_WRONLY 1u
#define U_CREAT 0x40u
#define U_TRUNC 0x200u
#define MAXLEN (1024u * 1024u)
#define CHUNK (64u * 1024u)
#define LOCK_PATH "/tmp/.ub820/store/usb_owner.lock"
#define DIR "/mnt/usb/ub820"

static unsigned char src[MAXLEN + 1], back[MAXLEN + 1];

/* --- raw syscalls (ARM EABI) --- */
static long sys3(long nr, long a, long b, long c) {
 register long r0 __asm__("r0") = a, r1 __asm__("r1") = b, r2 __asm__("r2") = c;
 register long r7 __asm__("r7") = nr;
 __asm__ volatile("svc 0" : "+r"(r0) : "r"(r1), "r"(r2), "r"(r7) : "memory");
 return r0;
}
#define S_READ 3
#define S_WRITE 4
#define S_OPEN 5
#define S_CLOSE 6
#define S_FLOCK 143
#define S_NANOSLEEP 162
#define S_EXIT_GROUP 248

static u32 slen(const char *s) { u32 n = 0; while (s[n]) n++; return n; }
static void out(int fd, const char *s) { sys3(S_WRITE, fd, (long)s, slen(s)); }
static void say(const char *a, const char *b) { out(2, "ufsput: "); out(2, a); if (b) { out(2, " "); out(2, b); } out(2, "\n"); }
static void num(int fd, long v) {
 char b[16]; int i = 15; int neg = v < 0; unsigned long u = neg ? -v : v; b[i] = 0;
 do { b[--i] = '0' + u % 10; u /= 10; } while (u);
 if (neg) b[--i] = '-';
 out(fd, b + i);
}
static void sleep_ms(long ms) { long ts[2] = { ms / 1000, (ms % 1000) * 1000000L }; sys3(S_NANOSLEEP, (long)ts, 0, 0); }
static char *cat(char *d, const char *s) { while (*s) *d++ = *s++; *d = 0; return d; }
static int ends_ci(const char *s, const char *ext) {
 u32 n = slen(s), m = slen(ext); if (n <= m) return 0;
 for (u32 i = 0; i < m; i++) if ((s[n - m + i] | 0x20) != ext[i]) return 0;
 return 1;
}

static int stick_read(const char *path, u32 *got) {
 u32 h; u64 done; u32 n = 0; int rc;
 if ((rc = UFS_Open(path, U_RDONLY, 0, &h)) != 0) return rc ? rc : -1;
 for (;;) {
  done = 0;
  rc = UFS_Read(h, back + n, (MAXLEN + 1 - n) < CHUNK ? (MAXLEN + 1 - n) : CHUNK, &done);
  if (rc || !done) break;
  n += (u32)done;
  if (n > MAXLEN) break;
 }
 UFS_Close(h);
 *got = n;
 return rc;
}

static int run(int argc, char **argv) {
 char target[300], temp[300], *p;
 const char *name;
 long fd, n; u32 len = 0, got, i, h; u64 done; int rc, lock = -1;
 int del;
 if (argc != 3) { out(2, "usage: ufsput <file in RAM> <name.srt> | ufsput -d <name.srt>\n"); return 2; }
 del = argv[1][0] == '-' && argv[1][1] == 'd' && !argv[1][2];
 name = argv[2];
 for (p = (char *)name; *p; p++) if (*p == '/' || *p == '\\') { say("name may not contain a folder:", name); return 2; }
 if (slen(name) > 200 || name[0] == '.' ||
     !(ends_ci(name, ".srt") || ends_ci(name, ".sup") || ends_ci(name, ".txt"))) {
  say("name must end in .srt, .sup or .txt (max 200 bytes):", name); return 2;
 }
 if (del) goto locked;
 /* source from RAM */
 fd = sys3(S_OPEN, (long)argv[1], 0, 0);
 if (fd < 0) { say("cannot open source", argv[1]); return 3; }
 while ((n = sys3(S_READ, fd, (long)(src + len), MAXLEN + 1 - len)) > 0) { len += (u32)n; if (len > MAXLEN) break; }
 sys3(S_CLOSE, fd, 0, 0);
 if (n < 0 || len == 0 || len > MAXLEN) { say("source unreadable, empty or larger than 1 MB:", argv[1]); return 3; }

 locked:
 p = cat(target, DIR "/"); cat(p, name);
 p = cat(temp, target); cat(p, ".new");

 /* Helper's store lock: exclusive, so neither a store job nor the subtitle
  * listing touches the stick while we write. Wait up to 10 s. */
 lock = (int)sys3(S_OPEN, (long)LOCK_PATH, 0 /* O_RDONLY */, 0);
 if (lock < 0) { say("Helper's store lock not found; is UB820 Helper running?", LOCK_PATH); return 4; }
 for (i = 0; sys3(S_FLOCK, lock, 2 | 4 /* LOCK_EX|LOCK_NB */, 0) != 0; i++) {
  if (i >= 100) { say("stick is busy (Helper is using it); try again", 0); return 4; }
  sleep_ms(100);
 }

 if ((rc = UFS_Init()) != 0) { say("UFS_Init failed", 0); return 5; }
 if (del) {
  if ((rc = UFS_Unlink(target)) != 0) { say("could not remove", target); return 6; }
  out(1, "REMOVED "); out(1, target); out(1, "\n");
  return 0;
 }
 UFS_MkDir(DIR, 0755);   /* fine if it already exists */

 UFS_Unlink(temp);
 if ((rc = UFS_Open(temp, U_WRONLY | U_CREAT | U_TRUNC, 0644, &h)) != 0) { say("cannot create", temp); out(2, "  code "); num(2, rc); out(2, "\n"); return 6; }
 for (i = 0; i < len; ) {
  u32 part = len - i < CHUNK ? len - i : CHUNK;
  done = 0;
  if ((rc = UFS_Write(h, src + i, part, &done)) != 0 || done != part) { UFS_Close(h); UFS_Unlink(temp); say("write failed on", temp); return 6; }
  i += part;
 }
 if (UFS_Close(h) != 0) { UFS_Unlink(temp); say("close failed on", temp); return 6; }

 got = 0;
 if (stick_read(temp, &got) != 0 || got != len) { UFS_Unlink(temp); say("read-back failed for", temp); return 7; }
 for (i = 0; i < len; i++) if (back[i] != src[i]) { UFS_Unlink(temp); say("read-back differs for", temp); return 7; }

 UFS_Unlink(target);   /* replace an older copy (ENOENT is fine) */
 if ((rc = UFS_Rename(temp, target)) != 0) { say("rename failed to", target); return 8; }

 out(1, "OK "); out(1, target); out(1, " ("); num(1, len); out(1, " bytes)\n");
 return 0;   /* the lock goes with the process */
}

__attribute__((used)) void ufsput_main(long *sp) {
 int argc = (int)sp[0];
 char **argv = (char **)(sp + 1);
 sys3(S_EXIT_GROUP, run(argc, argv), 0, 0);
 for (;;) {}
}

__asm__(
 ".text\n.global _start\n.type _start,%function\n"
 "_start:\n"
 " mov r0, sp\n"
 " bic sp, sp, #7\n"
 " bl ufsput_main\n");
