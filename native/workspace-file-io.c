// Minimal POSIX primitives missing from std.sys.Fs. Never follow a link or
// replace a destination. Callers supply scoped relative paths, never shell text.
#define _GNU_SOURCE
#include <sys/stat.h>
#include <sys/file.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <sys/types.h>
#include <fcntl.h>
#include <errno.h>
#include <dirent.h>
#include <unistd.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#ifdef __APPLE__
#include <copyfile.h>
#else
#include <sys/xattr.h>
#include <sys/syscall.h>
#include <linux/fs.h>
#endif
#define DIRFLAGS (O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)
#define check(expr) do { if (!(expr)) exit(1); } while (0)
static int same(struct stat a, struct stat b) {
    return a.st_dev==b.st_dev && a.st_ino==b.st_ino;
}
static int confirmed(struct stat st,const char *expected) {
#ifdef __APPLE__
    struct timespec changed=st.st_ctimespec;
#else
    struct timespec changed=st.st_ctim;
#endif
    char identity[96];
    snprintf(identity,sizeof identity,"%llu:%llu:%llu",(unsigned long long)st.st_dev,
             (unsigned long long)st.st_ino,(unsigned long long)changed.tv_sec*1000000000ULL+changed.tv_nsec);
    return !strcmp(identity,expected);
}
static int local_file(struct stat st) {
#ifdef __APPLE__
    if (st.st_flags & SF_DATALESS) return 0; // Never hydrate a placeholder.
#endif
    return S_ISREG(st.st_mode) && st.st_nlink==1;
}
static int empty_folder(int parent,const char *name,struct stat expected) {
    if (!S_ISDIR(expected.st_mode) || expected.st_uid!=geteuid()) return 0;
#ifdef __APPLE__
    if (expected.st_flags & SF_DATALESS) return 0;
#endif
    int fd=openat(parent,name,DIRFLAGS);
    if (fd<0) return 0;
    DIR *dir=fdopendir(fd);
    if (!dir) { close(fd); return 0; }
    struct stat actual;
    int ok=fstat(fd,&actual)==0 && same(expected,actual);
    while (ok) {
        errno=0;
        struct dirent *entry=readdir(dir);
        if (!entry) { ok=errno==0; break; }
        if (strcmp(entry->d_name,".") && strcmp(entry->d_name,"..")) ok=0;
    }
    closedir(dir);
    return ok;
}
static int child(int parent,const char *name,int create) {
    check(name && *name && strcmp(name,".") && strcmp(name,"..") && !strchr(name,'/'));
    if (create) check(mkdirat(parent,name,0700)==0 || errno==EEXIST);
    int fd=openat(parent,name,DIRFLAGS);
    check(fd>=0);
    return fd;
}
static int state(int home) {
    int fd=child(child(child(child(home,".local",1),"share",1),"workstation",1),"file-ops",1);
    struct stat st;
    check(fstat(fd,&st)==0 && st.st_uid==geteuid() && !(st.st_mode&077));
    check(flock(fd,LOCK_EX|LOCK_NB)==0);
    return fd;
}
static int parent(int home,const char *path,char *name) {
    char tmp[501]; check(path && strlen(path)<=500 && !strpbrk(path,"\r\n\t"));
    strcpy(tmp,path);
    char *p=tmp,*root=strsep(&p,"/");
    check(!strcmp(root,"Projects")||!strcmp(root,"Documents")||!strcmp(root,"Downloads")||
          !strcmp(root,"Desktop")||!strcmp(root,"Pictures"));
    int fd=child(home,root,0);
    while (p) {
        char *part=strsep(&p,"/");
        check(*part && *part!='.' && strlen(part)<=255);
        if (!p) { strcpy(name,part); return fd; }
        int next=child(fd,part,0);close(fd);fd=next;
    }
    exit(1);
}
static int exclusive(int from,const char *src,int to,const char *dst) {
#ifdef __APPLE__
    return renameatx_np(from,src,to,dst,RENAME_EXCL);
#else
    return syscall(SYS_renameat2,from,src,to,dst,RENAME_NOREPLACE);
#endif
}
// Limit expanding compressed data, use descriptors only, and ignore any
// embedded pathname. The parent publishes the result only on success.
static int gzip_file(int in,int out,int expand) {
    pid_t pid=fork();
    if(pid<0) return 0;
    if(pid==0) {
        struct rlimit max={20*1024*1024,20*1024*1024};
        if (setrlimit(RLIMIT_FSIZE,&max) || dup2(in,0)<0 || dup2(out,1)<0) _exit(1);
        char *env[]={NULL};
        execle("/usr/bin/gzip","gzip",expand?"-dc":"-nc",(char *)NULL,env);
        execle("/bin/gzip","gzip",expand?"-dc":"-nc",(char *)NULL,env);
        _exit(1);
    }
    int status;
    return waitpid(pid,&status,0)==pid && WIFEXITED(status) && WEXITSTATUS(status)==0;
}
#ifndef __APPLE__
static int copy_attrs(int in,int out) {
    // Preserve user metadata only. Decline ACLs and security attributes
    // rather than silently widening access or copying privileged flags.
    char keys[65536],data[65536];
    ssize_t len=flistxattr(in,keys,sizeof keys);
    if(len<0 || flistxattr(out,NULL,0)!=0) return 0;
    for (char *key=keys; key<keys+len; key+=strlen(key)+1) {
        if(strncmp(key,"user.",5)) return 0;
        ssize_t n=fgetxattr(in,key,data,sizeof data);
        if(n<0 || fsetxattr(out,key,data,n,XATTR_CREATE)) return 0;
    }
    return 1;
}
#endif
static void duplicate(int from,const char *src,int to,const char *dst,const char *op,const char *expected) {
    struct stat a,b,prior;
    check(fstatat(from,src,&prior,AT_SYMLINK_NOFOLLOW)==0 && local_file(prior));
    int in=openat(from,src,O_RDONLY|O_NOFOLLOW|O_NONBLOCK);
    // Plain copies use bounded memory. Do not increase archive limits.
    off_t limit=(!strcmp(op,"duplicate") ? 256 : 16)*1024*1024;
    check(in>=0 && fstat(in,&a)==0 && local_file(a) && same(a,prior) && confirmed(a,expected) &&
          a.st_size<=limit && a.st_uid==geteuid() && !(a.st_mode&07000));
    struct stat existing;
    check(fstatat(to,dst,&existing,AT_SYMLINK_NOFOLLOW)<0 && errno==ENOENT);
    char tmp[90]; snprintf(tmp,sizeof tmp,".workspace-copy-%ld",(long)getpid());
    int out=openat(to,tmp,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0600); check(out>=0);
    int ok;
    if(strcmp(op,"duplicate")) ok=gzip_file(in,out,!strcmp(op,"expand"));
    else {
#ifdef __APPLE__
    ok=fcopyfile(in,out,NULL,COPYFILE_ALL)==0;
#else
    ok=copy_attrs(in,out);
    char bytes[65536]; ssize_t n=0;
    off_t remaining=a.st_size;
    while (ok && remaining>0) {
        n=read(in,bytes,sizeof bytes);
        ok=n>0 && write(out,bytes,n)==n;
        remaining-=n;
    }
    struct timespec ts[2]={a.st_atim,a.st_mtim};
    ok=ok && fchmod(out,a.st_mode&0777)==0 && futimens(out,ts)==0;
#endif
    }
    ok=ok && fsync(out)==0 && fstat(in,&b)==0 && a.st_size==b.st_size &&
       fstatat(from,src,&prior,AT_SYMLINK_NOFOLLOW)==0 && same(a,prior);
    if (ok && !strcmp(op,"duplicate")) ok=fstat(out,&existing)==0 && existing.st_size==a.st_size;
#ifdef __APPLE__
    ok=ok && a.st_ctimespec.tv_sec==b.st_ctimespec.tv_sec && a.st_ctimespec.tv_nsec==b.st_ctimespec.tv_nsec;
#else
    ok=ok && a.st_ctim.tv_sec==b.st_ctim.tv_sec && a.st_ctim.tv_nsec==b.st_ctim.tv_nsec;
#endif
    if (!ok || exclusive(to,tmp,to,dst)) { unlinkat(to,tmp,0); exit(1); }
}
int main(int argc,char **argv) {
    umask(077);
    check(argc>1 && argc==(!strcmp(argv[1],"restore") ? 4 : 5));
    int home=open(getenv("HOME"),DIRFLAGS);check(home>=0);
    char src[256],dst[256];
    const char *op=argv[1],*a=argv[2],*b=argv[3];
    if (!strcmp(op,"mkdir")) {
        int to=parent(home,b,dst);
        struct stat actual;
        check(fstat(to,&actual)==0 && confirmed(actual,argv[4]));
        check(mkdirat(to,dst,0700)==0); return 0;
    }
    if (!strcmp(op,"duplicate") || !strcmp(op,"gzip") || !strcmp(op,"expand")) {
        int from=parent(home,a,src),to=parent(home,b,dst);
        duplicate(from,src,to,dst,op,argv[4]);return 0;
    }
    // Record a durable intent before each move. The journal also serves as
    // recoverable private trash. No user files are ever unlinked.
    int journal=state(home);
    int restore=!strcmp(op,"restore");
    int folder=!strcmp(op,"movedir") || !strcmp(op,"trashdir");
    int trash=!strcmp(op,"trash") || !strcmp(op,"trashdir");
    check(restore || folder || trash || !strcmp(op,"move"));
    if (restore) check(strlen(a)==32 && strspn(a,"0123456789abcdef")==32);
    char id[33],record[50];
    if (restore) strcpy(id,a);
    else {
        unsigned char random[16];int rnd=open("/dev/urandom",O_RDONLY);
        check(read(rnd,random,16)==16);
        for(int i=0;i<16;i++) snprintf(id+2*i,3,"%02x",random[i]);
    }
    snprintf(record,sizeof record,"%s.log",id);
    if (restore) {
        int fd=openat(journal,record,O_RDONLY|O_NOFOLLOW|O_NONBLOCK); struct stat data;
        check(fd>=0 && fstat(fd,&data)==0 && S_ISREG(data.st_mode));
        char log[1100];ssize_t n=read(fd,log,sizeof(log)-1);check(n>0);log[n]=0;
        char *p=log,*original=strsep(&p,"\n"),*current=strsep(&p,"\n");
        unsigned long long dev,ino;int end=0;
        check(p && sscanf(p,"%llu %llu%n",&dev,&ino,&end)==2);
        folder=!strcmp(p+end," dir\n");
        check(folder || !strcmp(p+end,"\n"));
        int to=parent(home,original,dst),from=journal;
        if (*current) from=parent(home,current,src);else strcpy(src,id);
        struct stat actual;
        check(fstatat(from,src,&actual,AT_SYMLINK_NOFOLLOW)==0 &&
              (folder ? empty_folder(from,src,actual) : local_file(actual)) &&
              dev==(unsigned long long)actual.st_dev && ino==(unsigned long long)actual.st_ino);
        check(exclusive(from,src,to,dst)==0);
        unlinkat(journal,record,0); return 0;
    }
    int from=parent(home,a,src),to=journal;
    if(trash) strcpy(dst,id);else to=parent(home,b,dst);
    struct stat before,after;
    check(fstatat(from,src,&before,AT_SYMLINK_NOFOLLOW)==0 && confirmed(before,argv[4]) &&
          (folder ? empty_folder(from,src,before) : local_file(before)));
    int fd=openat(journal,record,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0600);check(fd>=0);
    check(dprintf(fd,"%s\n%s\n%llu %llu%s\n",a,trash?"":b,(unsigned long long)before.st_dev,(unsigned long long)before.st_ino,folder?" dir":"")>0);
    check(fsync(fd)==0 && fsync(journal)==0);
    if(fstatat(from,src,&after,AT_SYMLINK_NOFOLLOW) || !same(before,after) || !confirmed(after,argv[4]) ||
       !(folder ? empty_folder(from,src,after) : local_file(after)) ||
       exclusive(from,src,to,dst)) { unlinkat(journal,record,0);return 1; }
    check(fstatat(to,dst,&after,AT_SYMLINK_NOFOLLOW)==0 && same(before,after));
    return 0;
}
