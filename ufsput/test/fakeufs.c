/* Fake libufs for tests: maps /mnt/usb to $FAKEUSB on the host, with the stock calling conventions
 * ufsput relies on (stat buffer: mode at 0x10, size at 0x30; "no such name" 0xffffd886; dir entry:
 * type at [10] (4 dir, 8 file), name at +11). Set FAKE_NO_XDIR_RENAME=1 to refuse renames between
 * folders, so the copy fallback of "mv" gets tested too. */
#include <dirent.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#define ENOENT_U ((int)0xffffd886)
static char *map(const char *p){static char b[4][1024];static int i;i=(i+1)&3;snprintf(b[i],1024,"%s%s",getenv("FAKEUSB"),p+8);return b[i];}
int UFS_Init(void){return 0;}
int UFS_Open(const char *p,unsigned f,unsigned m,unsigned *h){int fd=open(map(p),(f&1?O_WRONLY:O_RDONLY)|(f&0x40?O_CREAT:0)|(f&0x200?O_TRUNC:0),m);if(fd<0)return ENOENT_U;*h=fd;return 0;}
int UFS_Read(unsigned h,void*b,unsigned long long n,unsigned long long*d){long r=read(h,b,n);if(r<0)return -5;*d=r;return 0;}
int UFS_Write(unsigned h,const void*b,unsigned long long n,unsigned long long*d){long r=write(h,b,n);if(r<0)return -5;*d=r;return 0;}
int UFS_Close(unsigned h){return close(h)?-5:0;}
static const char *dirof(const char *p,char *o){strcpy(o,p);char *s=strrchr(o,'/');if(s)*s=0;return o;}
int UFS_Rename(const char*a,const char*b){char da[1024],db[1024];if(getenv("FAKE_NO_XDIR_RENAME")&&strcmp(dirof(a,da),dirof(b,db)))return -22;char x[1024];strcpy(x,map(a));return rename(x,map(b))?-2:0;}
int UFS_Unlink(const char*p){return unlink(map(p))?ENOENT_U:0;}
int UFS_MkDir(const char*p,unsigned m){return mkdir(map(p),m)?-17:0;}
int UFS_RmDir(const char*p){return rmdir(map(p))?-39:0;}
int UFS_Stat(const char*p,void*st){struct stat s;if(stat(map(p),&s))return ENOENT_U;unsigned char*b=st;unsigned mode=S_ISDIR(s.st_mode)?0x41ed:0x81a4;memcpy(b+0x10,&mode,4);unsigned long long sz=s.st_size;memcpy(b+0x30,&sz,8);return 0;}
int UFS_OpenDir(const char*p,unsigned*h){DIR*d=opendir(map(p));if(!d)return ENOENT_U;*h=(unsigned)(unsigned long)d;return 0;}
int UFS_ReadDir(unsigned h,void*e,void**res){struct dirent*de=readdir((DIR*)(unsigned long)h);if(!de){*res=0;return 0;}unsigned char*b=e;memset(b,0,0x120);b[10]=de->d_type==DT_DIR?4:8;strncpy((char*)b+11,de->d_name,0x120-12);*res=e;return 0;}
int UFS_CloseDir(unsigned h){return closedir((DIR*)(unsigned long)h)?-5:0;}
