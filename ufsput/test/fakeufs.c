#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>
#include <stdlib.h>
static char *map(const char *p){static char b[2][512];static int i;i^=1;const char*r=getenv("FAKEUSB");snprintf(b[i],512,"%s%s",r,p+8);return b[i];}
int UFS_Init(void){return 0;}
int UFS_Open(const char *p,unsigned f,unsigned m,unsigned *h){int fd=open(map(p),(f&1?O_WRONLY:O_RDONLY)|(f&0x40?O_CREAT:0)|(f&0x200?O_TRUNC:0),m);if(fd<0)return -2;*h=fd;return 0;}
int UFS_Read(unsigned h,void*b,unsigned long long n,unsigned long long*d){long r=read(h,b,n);if(r<0)return -5;*d=r;return 0;}
int UFS_Write(unsigned h,const void*b,unsigned long long n,unsigned long long*d){long r=write(h,b,n);if(r<0)return -5;*d=r;return 0;}
int UFS_Close(unsigned h){return close(h)?-5:0;}
int UFS_Rename(const char*a,const char*b){char x[512];strcpy(x,map(a));return rename(x,map(b))?-2:0;}
int UFS_Unlink(const char*p){return unlink(map(p))?-2:0;}
int UFS_MkDir(const char*p,unsigned m){return mkdir(map(p),m)?-17:0;}
