/* ufsput: a small file tool for the folder ub820/ on the USB stick of a Panasonic UB820/UB824
 * running UB820 Helper. Everything goes through the firmware's own libufs, like Helper's store,
 * and nothing outside /mnt/usb/ub820 can be named.
 *
 *   ufsput ls    [dir]             list a folder: lines "d<TAB>name" or "f<TAB>size<TAB>name"
 *   ufsput put   <ram file> <path> copy a subtitle (.srt/.sup/.txt, max 1 MB) to ub820/<path>,
 *                                  creating missing folders; replaces an older copy
 *   ufsput rm    <path>            delete a file
 *   ufsput mkdir <dir>             create a folder (and missing parents)
 *   ufsput rmdir <dir>             delete an EMPTY folder
 *   ufsput mv    <from> <to>       rename or move a file or folder; never overwrites
 *   ufsput <ram file> <name>       old form of put        ufsput -d <name>   old form of rm
 *
 * Paths are relative to ub820/, use '/', and may not contain '..', '.', empty parts, '\' or
 * characters FAT does not allow. Every command takes Helper's store lock
 * (/tmp/.ub820/store/usb_owner.lock) exclusively, and always closes what it opens: libufs keeps
 * state shared between processes (see Helper's hosts/bdplay/ufs_gate.h).
 * Only libufs is imported; everything else is raw ARM EABI syscalls.
 * Exit codes: 0 ok, 2 usage/bad path, 3 source, 4 lock busy/missing, 5 UFS_Init,
 * 6 libufs call failed, 7 read-back differs, 8 rename, 9 not found, 10 exists, 11 folder not empty. */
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
extern int UFS_RmDir(const char *path);
extern int UFS_Stat(const char *path, void *st);
extern int UFS_OpenDir(const char *path, u32 *handle);
extern int UFS_ReadDir(u32 handle, void *entry, void **result);
extern int UFS_CloseDir(u32 handle);

#define U_RDONLY 0u
#define U_WRONLY 1u
#define U_CREAT 0x40u
#define U_TRUNC 0x200u
#define U_ENOENT ((int)0xffffd886)
#define U_SKIP ((int)0xffffd88b)          /* ReadDir: a child past the path limit, move on */
#define STAT_BYTES 104u
#define STAT_MODE 0x10u
#define STAT_SIZE 0x30u
#define S_IFMT 0xF000u
#define S_IFDIR 0x4000u
#define S_IFREG 0x8000u
#define MAXLEN (1024u * 1024u)
#define CHUNK (64u * 1024u)
#define PATHMAX 300u
#define MAXDEPTH 6
#define MAXENTRIES 2000
#define LOCK_PATH "/tmp/.ub820/store/usb_owner.lock"
#define ROOT "/mnt/usb/ub820"

static unsigned char src[MAXLEN + 1], back[MAXLEN + 1];
static unsigned char st[STAT_BYTES] __attribute__((aligned(8)));
static unsigned char dent[0x120] __attribute__((aligned(8)));

/* ---------- raw syscalls (ARM EABI) ---------- */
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
static int seq(const char *a, const char *b) { while (*a && *a == *b) { a++; b++; } return *a == *b; }
static void out(int fd, const char *s) { sys3(S_WRITE, fd, (long)s, slen(s)); }
static void say(const char *a, const char *b) { out(2, "ufsput: "); out(2, a); if (b) { out(2, " "); out(2, b); } out(2, "\n"); }
static void num(int fd, long long v) {
 char b[24]; int i = 23; unsigned long long u = v < 0 ? -v : v; b[i] = 0;
 do { b[--i] = '0' + u % 10; u /= 10; } while (u);
 if (v < 0) b[--i] = '-';
 out(fd, b + i);
}
static void code(int rc) { out(2, "  (code "); num(2, rc); out(2, ")\n"); }
static void sleep_ms(long ms) { long ts[2] = { ms / 1000, (ms % 1000) * 1000000L }; sys3(S_NANOSLEEP, (long)ts, 0, 0); }
static char *cat(char *d, const char *s) { while (*s) *d++ = *s++; *d = 0; return d; }
static int ends_ci(const char *s, const char *ext) {
 u32 n = slen(s), m = slen(ext); if (n <= m) return 0;
 for (u32 i = 0; i < m; i++) if ((s[n - m + i] | 0x20) != ext[i]) return 0;
 return 1;
}
static int sub_name(const char *s) { return ends_ci(s, ".srt") || ends_ci(s, ".sup") || ends_ci(s, ".txt"); }

/* ---------- paths: everything lives under ROOT ---------- */
/* Validate a path relative to ub820/ and build "/mnt/usb/ub820/<rel>" in out.
 * allow_root: an empty rel names ub820/ itself. Returns 0 or 2 (with a message). */
static int build(const char *rel, char *outp, int allow_root) {
 u32 n = slen(rel), part = 0, depth = 0;
 if (n == 0) { if (!allow_root) { say("a name is needed", 0); return 2; } cat(outp, ROOT); return 0; }
 if (n > 200) { say("path too long:", rel); return 2; }
 for (u32 i = 0; i <= n; i++) {
  unsigned char c = (unsigned char)rel[i];
  if (c == '/' || c == 0) {
   if (part == 0) { say("empty folder name in", rel); return 2; }
   if ((part == 1 && rel[i - 1] == '.') || (part == 2 && rel[i - 1] == '.' && rel[i - 2] == '.')) { say("'.' and '..' are not allowed:", rel); return 2; }
   if (rel[i - 1] == ' ' || rel[i - 1] == '.') { say("a name may not end in a space or '.':", rel); return 2; }
   if (++depth > MAXDEPTH) { say("too many folder levels:", rel); return 2; }
   part = 0; continue;
  }
  if (c < 0x20 || c == 0x7f || c == '\\' || c == ':' || c == '*' || c == '?' || c == '"' || c == '<' || c == '>' || c == '|') {
   say("character not allowed in:", rel); return 2;
  }
  if (part == 0 && c == ' ') { say("a name may not start with a space:", rel); return 2; }
  part++;
 }
 char *p = cat(outp, ROOT "/"); cat(p, rel);
 return 0;
}
static const char *base_name(const char *p) { const char *b = p; for (; *p; p++) if (*p == '/') b = p + 1; return b; }

/* ---------- libufs helpers (always close what they open) ---------- */
/* 0 absent, 1 file, 2 folder, <0 error; size out for files */
static int kind_of(const char *path, u64 *size) {
 for (u32 i = 0; i < STAT_BYTES; i++) st[i] = 0;
 int rc = UFS_Stat(path, st);
 if (rc == U_ENOENT) return 0;
 if (rc != 0) return rc < 0 ? rc : -1;
 u32 mode = (u32)st[STAT_MODE] | (u32)st[STAT_MODE + 1] << 8 | (u32)st[STAT_MODE + 2] << 16 | (u32)st[STAT_MODE + 3] << 24;
 if (size) { *size = 0; for (int i = 7; i >= 0; i--) *size = (*size << 8) | st[STAT_SIZE + i]; }
 if ((mode & S_IFMT) == S_IFDIR) return 2;
 if ((mode & S_IFMT) == S_IFREG) return 1;
 return 1;
}

/* Walk a folder. cb gets (is_dir, name, full path); return nonzero from cb to stop early.
 * Returns the count of real entries ('.' and '..' skipped), or <0 on an error. */
typedef int (*entry_cb)(int is_dir, const char *name, const char *full);
static int walk(const char *dir, entry_cb cb) {
 u32 h; void *res; int rc, count = 0, skips = 0;
 char full[PATHMAX + 260];
 if ((rc = UFS_OpenDir(dir, &h)) != 0) return rc < 0 ? rc : -1;
 for (;;) {
  for (u32 i = 0; i < sizeof dent; i++) dent[i] = 0;
  res = 0;
  rc = UFS_ReadDir(h, dent, &res);
  if (rc == U_SKIP && skips < 50) { skips++; continue; }
  if (rc != 0 || !res) break;
  dent[sizeof dent - 1] = 0;
  const char *name = (const char *)dent + 11;
  if (!name[0] || seq(name, ".") || seq(name, "..")) continue;
  if (++count > MAXENTRIES) break;
  if (cb) {
   char *p = cat(full, dir); p = cat(p, "/"); cat(p, name);
   if (cb(dent[10] == 4, name, full)) break;
  }
 }
 int crc = UFS_CloseDir(h);
 if (rc != 0 && rc != U_SKIP) return rc < 0 ? rc : -1;
 if (crc != 0) return crc < 0 ? crc : -1;
 return count;
}

static int print_entry(int is_dir, const char *name, const char *full) {
 if (is_dir) { out(1, "d\t"); out(1, name); out(1, "\n"); return 0; }
 u64 size = 0; kind_of(full, &size);
 out(1, "f\t"); num(1, (long long)size); out(1, "\t"); out(1, name); out(1, "\n");
 return 0;
}

/* mkdir -p below ROOT for the folders of path (up to the last '/' when parents_only) */
static int make_dirs(const char *path, int parents_only) {
 char buf[PATHMAX + 20];
 u32 n = slen(path), root = slen(ROOT);
 cat(buf, path);
 for (u32 i = root; i <= n; i++) {
  if (buf[i] != '/' && buf[i] != 0) continue;
  if (buf[i] == 0 && parents_only) break;
  char save = buf[i]; buf[i] = 0;
  int k = kind_of(buf, 0);
  if (k == 0) { int rc = UFS_MkDir(buf, 0755); if (rc != 0 && kind_of(buf, 0) != 2) { buf[i] = save; say("cannot create folder", buf); code(rc); return 6; } }
  else if (k == 1) { say("a file is in the way:", buf); return 10; }
  else if (k < 0) { say("cannot check", buf); code(k); return 6; }
  buf[i] = save;
 }
 return 0;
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

/* write src[0..len) to target via <target>.new + read-back + rename */
static int write_file(const char *target, u32 len) {
 char temp[PATHMAX + 30]; u32 h, i, got; u64 done; int rc;
 char *p = cat(temp, target); cat(p, ".new");
 UFS_Unlink(temp);
 if ((rc = UFS_Open(temp, U_WRONLY | U_CREAT | U_TRUNC, 0644, &h)) != 0) { say("cannot create", temp); code(rc); return 6; }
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
 UFS_Unlink(target);
 if ((rc = UFS_Rename(temp, target)) != 0) { say("rename failed to", target); code(rc); return 8; }
 return 0;
}

/* ---------- commands ---------- */
static int cmd_ls(const char *rel) {
 char dir[PATHMAX]; int rc;
 if ((rc = build(rel, dir, 1))) return rc;
 int k = kind_of(dir, 0);
 if (k == 0) { if (!rel[0]) return 0; say("no such folder:", rel); return 9; }
 if (k == 1) { say("not a folder:", rel); return 2; }
 if (k < 0) { say("cannot check", rel); code(k); return 6; }
 int n = walk(dir, print_entry);
 if (n < 0) { say("cannot list", rel[0] ? rel : "ub820"); code(n); return 6; }
 return 0;
}

static int cmd_put(const char *from, const char *rel) {
 char target[PATHMAX]; long fd, n; u32 len = 0; int rc;
 if ((rc = build(rel, target, 0))) return rc;
 if (!sub_name(base_name(rel))) { say("name must end in .srt, .sup or .txt:", rel); return 2; }
 fd = sys3(S_OPEN, (long)from, 0, 0);
 if (fd < 0) { say("cannot open source", from); return 3; }
 while ((n = sys3(S_READ, fd, (long)(src + len), MAXLEN + 1 - len)) > 0) { len += (u32)n; if (len > MAXLEN) break; }
 sys3(S_CLOSE, fd, 0, 0);
 if (n < 0 || len == 0 || len > MAXLEN) { say("source unreadable, empty or larger than 1 MB:", from); return 3; }
 if ((rc = make_dirs(target, 1))) return rc;
 if (kind_of(target, 0) == 2) { say("a folder has that name:", rel); return 10; }
 if ((rc = write_file(target, len))) return rc;
 out(1, "OK "); out(1, target); out(1, " ("); num(1, len); out(1, " bytes)\n");
 return 0;
}

static int cmd_rm(const char *rel) {
 char target[PATHMAX]; int rc;
 if ((rc = build(rel, target, 0))) return rc;
 int k = kind_of(target, 0);
 if (k == 0) { say("no such file:", rel); return 9; }
 if (k == 2) { say("that is a folder, use rmdir:", rel); return 2; }
 if (k < 0) { say("cannot check", rel); code(k); return 6; }
 if ((rc = UFS_Unlink(target)) != 0) { say("could not remove", target); code(rc); return 6; }
 out(1, "REMOVED "); out(1, target); out(1, "\n");
 return 0;
}

static int cmd_mkdir(const char *rel) {
 char dir[PATHMAX]; int rc;
 if ((rc = build(rel, dir, 0))) return rc;
 if ((rc = make_dirs(dir, 0))) return rc;
 out(1, "OK "); out(1, dir); out(1, "\n");
 return 0;
}

static int cmd_rmdir(const char *rel) {
 char dir[PATHMAX]; int rc;
 if ((rc = build(rel, dir, 0))) return rc;
 int k = kind_of(dir, 0);
 if (k == 0) { say("no such folder:", rel); return 9; }
 if (k == 1) { say("that is a file, use rm:", rel); return 2; }
 if (k < 0) { say("cannot check", rel); code(k); return 6; }
 int n = walk(dir, 0);
 if (n < 0) { say("cannot list", rel); code(n); return 6; }
 if (n > 0) { say("folder is not empty:", rel); return 11; }
 if ((rc = UFS_RmDir(dir)) != 0) { say("could not remove folder", dir); code(rc); return 6; }
 out(1, "REMOVED "); out(1, dir); out(1, "\n");
 return 0;
}

static int cmd_mv(const char *rfrom, const char *rto) {
 char from[PATHMAX], to[PATHMAX]; int rc; u32 got = 0;
 if ((rc = build(rfrom, from, 0)) || (rc = build(rto, to, 0))) return rc;
 int k = kind_of(from, 0);
 if (k == 0) { say("not found:", rfrom); return 9; }
 if (k < 0) { say("cannot check", rfrom); code(k); return 6; }
 if (k == 2) {   /* a folder may not move into itself */
  u32 n = slen(from);
  int inside = 1; for (u32 i = 0; i < n; i++) if (to[i] != from[i]) { inside = 0; break; }
  if (inside && (to[n] == '/' || to[n] == 0)) { say("cannot move a folder into itself:", rto); return 2; }
 } else if (!sub_name(base_name(rto))) { say("name must end in .srt, .sup or .txt:", rto); return 2; }
 if (kind_of(to, 0) != 0) { say("already exists:", rto); return 10; }
 if ((rc = make_dirs(to, 1))) return rc;
 if ((rc = UFS_Rename(from, to)) == 0) { out(1, "MOVED "); out(1, from); out(1, " -> "); out(1, to); out(1, "\n"); return 0; }
 if (k == 2) { say("could not move folder", from); code(rc); return 8; }
 /* file: copy, verify, then remove the original */
 if (stick_read(from, &got) != 0 || got == 0 || got > MAXLEN) { say("rename failed and cannot copy", from); code(rc); return 8; }
 for (u32 i = 0; i < got; i++) src[i] = back[i];
 if ((rc = write_file(to, got))) return rc;
 if ((rc = UFS_Unlink(from)) != 0) { say("copied, but could not remove the original", from); code(rc); return 6; }
 out(1, "MOVED "); out(1, from); out(1, " -> "); out(1, to); out(1, " (copied)\n");
 return 0;
}

static int usage(void) {
 out(2, "usage: ufsput ls [dir] | put <ram file> <path> | rm <path> | mkdir <dir> | rmdir <dir> | mv <from> <to>\n"
        "       (paths are relative to ub820/ on the stick)\n");
 return 2;
}

static int run(int argc, char **argv) {
 const char *c = argc > 1 ? argv[1] : "";
 int which = 0;   /* 1 ls 2 put 3 rm 4 mkdir 5 rmdir 6 mv */
 if (seq(c, "ls") && argc <= 3) which = 1;
 else if (seq(c, "put") && argc == 4) which = 2;
 else if ((seq(c, "rm") || seq(c, "-d")) && argc == 3) which = 3;
 else if (seq(c, "mkdir") && argc == 3) which = 4;
 else if (seq(c, "rmdir") && argc == 3) which = 5;
 else if (seq(c, "mv") && argc == 4) which = 6;
 else if (argc == 3 && c[0] && c[0] != '-') which = 7;   /* old form: ufsput <ram file> <name> */
 if (!which) return usage();

 int lock = (int)sys3(S_OPEN, (long)LOCK_PATH, 0, 0);
 if (lock < 0) { say("Helper's store lock not found; is UB820 Helper running?", LOCK_PATH); return 4; }
 for (int i = 0; sys3(S_FLOCK, lock, 2 | 4 /* LOCK_EX|LOCK_NB */, 0) != 0; i++) {
  if (i >= 100) { say("stick is busy (Helper is using it); try again", 0); return 4; }
  sleep_ms(100);
 }
 if (UFS_Init() != 0) { say("UFS_Init failed", 0); return 5; }
 if (which != 1 && which != 3 && which != 5) { int rc = make_dirs(ROOT, 0); if (rc) return rc; }

 switch (which) {
 case 1: return cmd_ls(argc == 3 ? argv[2] : "");
 case 2: return cmd_put(argv[2], argv[3]);
 case 3: return cmd_rm(argv[2]);
 case 4: return cmd_mkdir(argv[2]);
 case 5: return cmd_rmdir(argv[2]);
 case 6: return cmd_mv(argv[2], argv[3]);
 default: return cmd_put(argv[1], argv[2]);
 }
}   /* the lock goes with the process */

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
