/* Link-time stand-in for the player's libufs.so (only the names matter; the real one is used at run time). */
int UFS_Init(void){return 0;} int UFS_Open(void){return 0;} int UFS_Read(void){return 0;} int UFS_Write(void){return 0;}
int UFS_Close(void){return 0;} int UFS_Rename(void){return 0;} int UFS_Unlink(void){return 0;} int UFS_MkDir(void){return 0;}
int UFS_RmDir(void){return 0;} int UFS_Stat(void){return 0;} int UFS_OpenDir(void){return 0;} int UFS_ReadDir(void){return 0;}
int UFS_CloseDir(void){return 0;}
