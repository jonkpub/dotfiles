// One version-bound record per note. Only hex text crosses the stdin/stdout
// pipes. Never open a source file, including for the access check.
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>
#ifdef __APPLE__
#include <sys/acl.h>
#include <sys/mount.h>
#include <sys/resource.h>
#define st_mtim st_mtimespec
#define st_ctim st_ctimespec
#else
#include <linux/magic.h>
#include <sys/vfs.h>
#endif

#define require(x) do { if (!(x)) exit(1); } while (0)
#define DIRFLAGS (O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)
static const char hex[]="0123456789abcdef";
static int same(struct stat a,struct stat b) {
    return a.st_dev==b.st_dev && a.st_ino==b.st_ino;
}
static struct stat info(int fd) {
    struct stat s;
    require(!fstat(fd,&s));
    return s;
}
static void local(int fd) {
    struct statfs fs;
    require(!fstatfs(fd,&fs));
#ifdef __APPLE__
    require(fs.f_flags&MNT_LOCAL);
#else
    switch ((unsigned long)fs.f_type) {
    case EXT4_SUPER_MAGIC: case BTRFS_SUPER_MAGIC: case XFS_SUPER_MAGIC:
    case TMPFS_MAGIC: case F2FS_SUPER_MAGIC: case OVERLAYFS_SUPER_MAGIC: return;
    default: exit(1);
    }
#endif
}
static void private_mode(int fd,mode_t mode) {
    struct stat s=info(fd);
    require(s.st_uid==geteuid() && (s.st_mode&07777)==mode);
#ifdef __APPLE__
    acl_t acl=acl_get_fd_np(fd,ACL_TYPE_EXTENDED);
    if (acl) { acl_entry_t e; require(acl_get_entry(acl,ACL_FIRST_ENTRY,&e)!=0); acl_free(acl); }
    else require(errno==ENOENT);
#endif
}
static int home(void) {
    char *path=getenv("HOME");
    require(path && path[0]=='/' && path[1]);
    char *copy=strdup(path+1),*rest=copy,*name;
    int fd=open("/",DIRFLAGS);
    while ((name=strsep(&rest,"/"))) {
        require(*name && strcmp(name,".") && strcmp(name,".."));
        int next=openat(fd,name,DIRFLAGS);
        require(next>=0);
        close(fd); fd=next;
    }
    free(copy);
    local(fd);
    struct stat s=info(fd);
    require(s.st_uid==geteuid() && !(s.st_mode&022));
    return fd;
}
static intmax_t ns(struct timespec t) {
    require(t.tv_sec>=0 && t.tv_sec<INT64_MAX/1000000000);
    return (intmax_t)t.tv_sec*1000000000+t.tv_nsec;
}
static void source(int base,const char *rel,const char *sig) {
    require(strlen(rel)<=224 && !strpbrk(rel,"\r\n") &&
            (!strncmp(rel,"Projects/",9) || !strncmp(rel,"Downloads/",10)));
    char path[225],*rest=strcpy(path,rel),*name;
    int fd=dup(base);
    dev_t dev=info(base).st_dev;
    for (;;) {
        name=strsep(&rest,"/");
        require(*name && *name!='.');
        if (!rest) break;
        int next=openat(fd,name,DIRFLAGS);
        struct stat d=info(next);
        require(d.st_dev==dev && (d.st_mode&0444) && (d.st_mode&0111));
        close(fd); fd=next;
    }
    struct stat s;
    require(!fstatat(fd,name,&s,AT_SYMLINK_NOFOLLOW) && S_ISREG(s.st_mode) &&
            s.st_dev==dev && s.st_uid==geteuid() && s.st_nlink==1 && (s.st_mode&0444));
#ifdef __APPLE__
    require(!(s.st_flags&SF_DATALESS));
#endif
    char actual[160];
    snprintf(actual,sizeof actual,"%ju:%ju:%ju:%jd:%jd:%u",(uintmax_t)dev,
             (uintmax_t)s.st_ino,(uintmax_t)s.st_size,ns(s.st_mtim),ns(s.st_ctim),(unsigned)s.st_mode);
    require(!strcmp(actual,sig) && !faccessat(fd,name,R_OK,AT_EACCESS));
    close(fd);
}
// Rewalk from HOME before publication. Never follow a redirected feature flag
// directory or mistake a failed permission check for an absent opt-out.
static int store(const char *rel,const char *sig,int create) {
    int fd=home();
    source(fd,rel,sig);
    dev_t dev=info(fd).st_dev;
    const char *parts[]={".local","share","workstation","file-notes"};
    for (int i=0;i<4;i++) {
        if (i==3) {
            int flags=openat(fd,"features",DIRFLAGS);
            if (flags<0) require(errno==ENOENT);
            else {
                struct stat s;
                require(fstatat(flags,"files.off",&s,AT_SYMLINK_NOFOLLOW)<0 && errno==ENOENT);
                close(flags);
            }
        }
        if (create) require(!mkdirat(fd,parts[i],0700) || errno==EEXIST);
        int next=openat(fd,parts[i],DIRFLAGS);
        struct stat d=info(next);
        require(d.st_dev==dev && d.st_uid==geteuid() && !(d.st_mode&022));
        close(fd); fd=next;
    }
    private_mode(fd,0700);
    return fd;
}
static int valid(const char *s) {
    return strlen(s)<=2048 && !(strlen(s)%2) && strspn(s,hex)==strlen(s);
}
static int dir=-1;
static char stage[48];
static struct stat staged;
static void cleanup(void) {
    struct stat s;
    if (*stage && !fstatat(dir,stage,&s,AT_SYMLINK_NOFOLLOW) && same(s,staged))
        unlinkat(dir,stage,0);
}
static void capacity(void) {
    DIR *list=fdopendir(dup(dir));
    require(list);
    int count=0;
    errno=0;
    while (readdir(list)) require(++count<=1025); // dot, dot-dot and up to 1023 records
    require(!errno);
    closedir(list);
}
int main(int argc,char **argv) {
    require(argc==5);
    const char *op=argv[1],*key=argv[2],*rel=argv[3],*sig=argv[4];
    int set=!strcmp(op,"set"),show=!strcmp(op,"show"),undo=!strcmp(op,"undo");
    require((set || show || undo || !strcmp(op,"clear")) && strlen(key)==64 && valid(key));
    umask(077);
#ifdef __APPLE__
    require(!setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES,IOPOL_SCOPE_PROCESS,
                            IOPOL_MATERIALIZE_DATALESS_FILES_OFF));
#endif
    char input[2050]={0};
    if (set) {
        size_t n=fread(input,1,sizeof input-1,stdin);
        require(n && feof(stdin) && !ferror(stdin) && n==strlen(input) && valid(input));
    }
    dir=store(rel,sig,set);
    require(!flock(dir,LOCK_EX|LOCK_NB));
    char record[4608],*current="",*previous="-";
    struct stat old;
    int exists=!fstatat(dir,key,&old,AT_SYMLINK_NOFOLLOW);
    if (exists) {
        require(S_ISREG(old.st_mode) && old.st_nlink==1 && old.st_size>0 && old.st_size<(off_t)sizeof record);
        int fd=openat(dir,key,O_RDONLY|O_NONBLOCK|O_NOFOLLOW|O_CLOEXEC);
        private_mode(fd,0600);
        require(same(info(fd),old) && read(fd,record,sizeof record)==old.st_size);
        close(fd);
        record[old.st_size]=0;
        char *p=record;
        require(strlen(record)==(size_t)old.st_size && !strcmp(strsep(&p,"\n"),rel) &&
                p && !strcmp(strsep(&p,"\n"),sig) && p);
        current=strsep(&p,"\n"); previous=p;
        require(previous && valid(current) && (!strcmp(previous,"-") || valid(previous)));
    } else {
        require(errno==ENOENT && set);
        capacity();
    }
    if (!show) {
        if (undo) require(strcmp(previous,"-"));
        else require(strcmp(input,current));
        snprintf(stage,sizeof stage,".draft-%ld",(long)getpid());
        int fd=openat(dir,stage,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0600);
        staged=info(fd);
        require(!atexit(cleanup));
        private_mode(fd,0600);
        require(dprintf(fd,"%s\n%s\n%s\n%s",rel,sig,undo?previous:input,undo?"-":current)>0);
        staged=info(fd);
        require(!fsync(fd) && !close(fd));
    }
#ifdef WORKSPACE_NOTES_FIXTURE
    if (getenv("NOTES_PAUSE")) raise(SIGSTOP);
#endif
    int again=store(rel,sig,0);
    require(same(info(dir),info(again)));
    struct stat now;
    if (exists) require(!fstatat(dir,key,&now,AT_SYMLINK_NOFOLLOW) && same(old,now) &&
                        now.st_nlink==1 && ns(now.st_ctim)==ns(old.st_ctim));
    else require(fstatat(dir,key,&now,AT_SYMLINK_NOFOLLOW)<0 && errno==ENOENT);
    if (show) return fputs(current,stdout)<0;
    require(!fstatat(dir,stage,&now,AT_SYMLINK_NOFOLLOW) && same(now,staged) &&
            now.st_nlink==1 && ns(now.st_ctim)==ns(staged.st_ctim));
    if (exists) require(!renameat(dir,stage,dir,key));
    else {
#ifdef __APPLE__
        require(!renameatx_np(dir,stage,dir,key,RENAME_EXCL));
#else
        require(!renameat2(dir,stage,dir,key,RENAME_NOREPLACE));
#endif
    }
    *stage=0;
    require(!fsync(dir));
    return 0;
}
