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
#include <time.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#ifdef __APPLE__
#include <copyfile.h>
#ifdef __OBJC__
#import <Foundation/Foundation.h>
#include <pwd.h>
#include <sys/mount.h>
#endif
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
static void identity_of(struct stat st,char identity[96]) {
#ifdef __APPLE__
    struct timespec changed=st.st_ctimespec;
#else
    struct timespec changed=st.st_ctim;
#endif
    snprintf(identity,96,"%llu:%llu:%llu",(unsigned long long)st.st_dev,
             (unsigned long long)st.st_ino,(unsigned long long)changed.tv_sec*1000000000ULL+changed.tv_nsec);
}
static int confirmed(struct stat st,const char *expected) {
    char identity[96];
    identity_of(st,identity);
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
// A folder transaction is a single exclusive rename. Inspect metadata only,
// without following links or opening files. Bound depth, path size and count
// so a preview cannot turn into an unbounded scan of the user's projects.
struct inventory { unsigned long long checksum, bytes; unsigned count; };
static int safe_component(const char *name) {
    char lower[256];
    size_t n=strlen(name);
    if (!n || n>255 || *name=='.') return 0;
    for (size_t i=0;i<=n;i++) {
        unsigned char c=name[i];
        if (c && (c<32 || c==127)) return 0;
        lower[i]=(c>='A' && c<='Z') ? (char)(c+32) : (char)c;
    }
    const char *excluded[]={"node_modules","vendor","target","dist","build","generated",
        "secret","secrets","id_rsa","private","cache","__pycache__","venv","out","coverage",NULL};
    const char *parts[]={"credential","private.key",".generated.","password","token","api_key",
        "keychain","icloud",NULL};
    const char *ext[]={".key",".pem",".p12",".pfx",".app",".bundle",".framework",
        ".photoslibrary",".pkg",".kdbx",".rtfd",NULL};
    for (int i=0;excluded[i];i++) if (!strcmp(lower,excluded[i])) return 0;
    for (int i=0;parts[i];i++) if (strstr(lower,parts[i])) return 0;
    for (int i=0;ext[i];i++) {
        size_t m=strlen(ext[i]);
        if (n>=m && !strcmp(lower+n-m,ext[i])) return 0;
    }
    return strncmp(lower,"id_ed",5) && strncmp(lower,"id_ecdsa",8) && strncmp(lower,"id_dsa",6);
}
// Copy only an explicitly reviewed tree, into a new private staging directory.
// Keep work in the foreground bounded. The single-file worker is never spawned.
#define TREE_FILES 256
#define TREE_BYTES (16ULL*1024*1024)
static void duplicate(int,const char *,int,const char *,int,const char *,const char *,const char *);
#ifndef __APPLE__
static int copy_attrs(int,int);
#endif
static void inventory_dir(int parent,const char *name,struct stat expected,
                          struct inventory *tree,unsigned depth,size_t length,int target) {
    check(depth<=32 && S_ISDIR(expected.st_mode) && expected.st_uid==geteuid());
#ifdef __APPLE__
    check(!(expected.st_flags & SF_DATALESS));
#endif
    int fd=openat(parent,name,DIRFLAGS);
    struct stat actual;
    check(fd>=0 && fstat(fd,&actual)==0 && same(actual,expected));
    DIR *dir=fdopendir(fd); check(dir);
    for (;;) {
        errno=0;
        struct dirent *e=readdir(dir);
        if (!e) { check(!errno); break; }
        const char *item=e->d_name;
        if (!strcmp(item,".") || !strcmp(item,"..")) continue;
        size_t child_len=length+1+strlen(item);
        check(++tree->count<=4096 && child_len<=500 && safe_component(item));
        struct stat st;
        check(!fstatat(fd,item,&st,AT_SYMLINK_NOFOLLOW) && st.st_dev==expected.st_dev &&
              st.st_uid==geteuid() && (S_ISDIR(st.st_mode) || local_file(st)));
#ifdef __APPLE__
        struct timespec changed=st.st_ctimespec;
#else
        struct timespec changed=st.st_ctim;
#endif
        // Order-independent change detection, separate from inode checks.
        char key[512];
        int len=snprintf(key,sizeof key,"%llu:%llu:%llu:%llu:%ld:%u:%s",
            (unsigned long long)expected.st_ino,(unsigned long long)st.st_ino,
            (unsigned long long)st.st_size,(unsigned long long)changed.tv_sec,
            (long)changed.tv_nsec,(unsigned)st.st_mode,item);
        check(len>0 && (size_t)len<sizeof key);
        unsigned long long h=14695981039346656037ULL;
        for (int i=0;i<len;i++) h=(h^(unsigned char)key[i])*1099511628211ULL;
        tree->checksum+=h;
        if (target>=0) check(tree->count<=TREE_FILES && !(st.st_mode&07000));
        if (S_ISDIR(st.st_mode)) {
            int child=-1;
            if (target>=0) {
                check(!mkdirat(target,item,0700));
                child=openat(target,item,DIRFLAGS);
                check(child>=0);
            }
            inventory_dir(fd,item,st,tree,depth+1,child_len,child);
            if (child>=0) check(!close(child));
        } else {
            check(st.st_size>=0 && tree->bytes<=~0ULL-(unsigned long long)st.st_size);
            tree->bytes+=st.st_size;
            if (target>=0) {
                char identity[96];
                identity_of(st,identity);
                check(tree->bytes<=TREE_BYTES);
                duplicate(-1,NULL,fd,item,target,item,"duplicate",identity);
            }
        }
    }
    if (target>=0) {
        check(!(expected.st_mode&07000));
#ifdef __APPLE__
        check(!fcopyfile(fd,target,NULL,COPYFILE_METADATA));
#else
        struct timespec ts[2]={expected.st_atim,expected.st_mtim};
        check(copy_attrs(fd,target) && !fchmod(target,expected.st_mode&0777) && !futimens(target,ts));
#endif
        check(!fsync(target));
    }
    check(!closedir(dir));
}
static void inventory(int parent,const char *name,struct stat expected,char summary[64]) {
    struct inventory tree={0};
    inventory_dir(parent,name,expected,&tree,0,0,-1);
    snprintf(summary,64,"%u:%llu:%016llx",tree.count,tree.bytes,tree.checksum);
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
// Move the staged directory into place only after a final source inventory.
// Never recursively unlink a failed stage. An interruption can leave a private
// .folder-* entry for inspection, never a partially published destination.
static void copy_tree(int home,const char *src,const char *dst,char *identity) {
    char leaf[256],name[256],stage[64],summary[64],original[64];
    char *expected=strsep(&identity,"/");
    int from=parent(home,src,leaf),to=parent(home,dst,name);
    struct stat source,latest,target,staged;
    check(!fstatat(from,leaf,&source,AT_SYMLINK_NOFOLLOW) && confirmed(source,expected) &&
          S_ISDIR(source.st_mode) && !(source.st_mode&07000) &&
          fstatat(to,name,&latest,AT_SYMLINK_NOFOLLOW)<0 && errno==ENOENT);
    // Resolve ancestry using descriptors to handle case-insensitive volumes.
    int cursor=dup(to);
    for (int i=0;;i++) {
        struct stat above;
        check(i<256 && cursor>=0 && !fstat(cursor,&target) && !same(source,target));
        int up=openat(cursor,"..",DIRFLAGS);
        check(up>=0 && !fstat(up,&above));
        close(cursor);
        if (same(above,target)) { close(up);break; }
        cursor=up;
    }
    struct inventory tree={0};
    inventory_dir(from,leaf,source,&tree,0,0,-1);
    snprintf(original,sizeof original,"%u:%llu:%016llx",tree.count,tree.bytes,tree.checksum);
    check(tree.count<=TREE_FILES && tree.bytes<=TREE_BYTES &&
          (identity ? !strcmp(original,identity) : !tree.count));
    int journal=state(home);
    check(!fstat(journal,&target) && target.st_dev==source.st_dev &&
          !fstat(to,&target) && target.st_dev==source.st_dev && target.st_uid==geteuid());
    snprintf(stage,sizeof stage,".folder-%ld",(long)getpid());
    check(!mkdirat(journal,stage,0700));
    int fd=openat(journal,stage,DIRFLAGS);
    check(fd>=0 && !fstat(fd,&staged) && staged.st_uid==geteuid());
    struct inventory copied={0};
    inventory_dir(from,leaf,source,&copied,0,0,fd);
    check(copied.count==tree.count && copied.bytes==tree.bytes && copied.checksum==tree.checksum);
    inventory(from,leaf,source,summary);
    check(!strcmp(summary,original) && !fstatat(from,leaf,&latest,AT_SYMLINK_NOFOLLOW) &&
          confirmed(latest,expected) && !fstatat(journal,stage,&target,AT_SYMLINK_NOFOLLOW) &&
          same(staged,target) && !exclusive(journal,stage,to,name));
    check(!fsync(to) && !fsync(journal));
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
// Large copies run outside the service request loop. One advisory lock per
// user, private status without paths and cancellation scoped to the job ID.
static void copy_status(int journal,const char *id,const char *phase,off_t done,off_t total) {
    char name[64];
    snprintf(name,sizeof name,".copy-%s",id);
    int fd=openat(journal,name,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0600);
    if (fd<0) return;
    int ok=dprintf(fd,"%s\n%s\n%lld / %lld bytes",phase,id,(long long)done,(long long)total)>0;
    if (close(fd) || !ok || renameat(journal,name,journal,"copy-status"))
        unlinkat(journal,name,0);
}
// A terminated worker can leave an unpublished temporary file. Recovery is
// explicit and may only remove the recorded scratch inode, never the target.
static void recover_copy(int home,const char *id,int preview) {
    check(strlen(id)==32 && strspn(id,"0123456789abcdef")==32);
    int journal=state(home);
    int lock=openat(journal,"copy-lock",O_RDWR|O_NOFOLLOW|O_NONBLOCK);
    struct stat st;
    check(lock>=0 && !fstat(lock,&st) && local_file(st) && st.st_uid==geteuid());
    if (flock(lock,LOCK_EX|LOCK_NB)) { check(errno==EWOULDBLOCK && preview); puts("running");return; }
    int fd=openat(journal,"copy-intent",O_RDONLY|O_NOFOLLOW|O_NONBLOCK);
    check(fd>=0 && !fstat(fd,&st) && local_file(st) && st.st_uid==geteuid() && !(st.st_mode&077));
    char record[800];ssize_t n=read(fd,record,sizeof record-1);
    check(n>0 && st.st_size==n && !memchr(record,0,n));record[n]=0;
    char *p=record,*job=strsep(&p,"\n"),*path=strsep(&p,"\n"),*tmp=strsep(&p,"\n");
    check(p && !strcmp(job,id) && !strncmp(tmp,".workspace-copy-",16) &&
          strlen(tmp)>16 && strspn(tmp+16,"0123456789")==strlen(tmp+16));
    unsigned long long dev,ino;
    check(sscanf(p,"%llu %llu",&dev,&ino)==2);
    char dst[256]; int to=parent(home,path,dst);
    int published=0;
    if (fstatat(to,tmp,&st,AT_SYMLINK_NOFOLLOW)) {
        check(errno==ENOENT);
        published=!fstatat(to,dst,&st,AT_SYMLINK_NOFOLLOW) &&
            dev==(unsigned long long)st.st_dev && ino==(unsigned long long)st.st_ino;
    } else {
        check(local_file(st) && st.st_uid==geteuid() &&
            dev==(unsigned long long)st.st_dev && ino==(unsigned long long)st.st_ino);
        if (!preview) check(!unlinkat(to,tmp,0));
    }
    if (preview) { puts("interrupted");return; }
    copy_status(journal,id,published?"Copied":"Interrupted",0,0);
    unlinkat(journal,"copy-intent",0);
    check(!fsync(journal));
}
static int copy_worker(int journal,const char *path,int in,int out,struct stat st,int to,const char *tmp,
                       int from,const char *src,const char *dst,const char *identity) {
    int lock=openat(journal,"copy-lock",O_CREAT|O_RDWR|O_NOFOLLOW|O_NONBLOCK,0600);
    struct stat ls;
    if (lock<0 || fstat(lock,&ls) || !local_file(ls) || ls.st_uid!=geteuid() || flock(lock,LOCK_EX|LOCK_NB)) return 0;
    char id[33],cancel[64]; unsigned char rand[16];
    int rnd=open("/dev/urandom",O_RDONLY);
    if (rnd<0 || read(rnd,rand,sizeof rand)!=sizeof rand) return 0;
    close(rnd);
    for(int i=0;i<16;i++) snprintf(id+2*i,3,"%02x",rand[i]);
    snprintf(cancel,sizeof cancel,"cancel-%s",id);
    // Require cleanup of any previous interrupted job before reusing its slot.
    int intent=openat(journal,"copy-intent",O_CREAT|O_EXCL|O_WRONLY|O_NOFOLLOW,0600);
    if (intent<0) return 0;
    int saved=!fstat(out,&ls) && dprintf(intent,"%s\n%s\n%s\n%llu %llu",id,path,tmp,
        (unsigned long long)ls.st_dev,(unsigned long long)ls.st_ino)>0 && !fsync(intent) && !fsync(journal);
    close(intent);
    if (!saved) { unlinkat(journal,"copy-intent",0);return 0; }
    copy_status(journal,id,"Copying",0,st.st_size);
    if (flock(journal,LOCK_UN)) return 0;
    pid_t pid=fork();
    if (pid<0) { unlinkat(journal,"copy-intent",0); copy_status(journal,id,"Failed",0,st.st_size); return 0; }
    if (pid>0) return 1;
    int devnull=open("/dev/null",O_RDWR);
    if (devnull<0 || dup2(devnull,0)<0 || dup2(devnull,1)<0 || dup2(devnull,2)<0) _exit(1);
    setsid();
    off_t done=0,last=0;
    int ok=1,cancelled=0;
    static char buf[1024*1024];
    struct stat item;
    while (done<st.st_size) {
        if (!fstatat(journal,cancel,&item,AT_SYMLINK_NOFOLLOW)) { cancelled=1;ok=0;break; }
        off_t remaining=st.st_size-done;
        ssize_t n=read(in,buf,remaining<(off_t)sizeof buf ? (size_t)remaining : sizeof buf);
        if(n<=0 || write(out,buf,(size_t)n)!=n) { ok=0;break; }
        done+=n;
        if (done-last>=16*1024*1024) {
            copy_status(journal,id,"Copying",done,st.st_size);
            last=done;
        }
    }
#ifdef __APPLE__
    ok=ok && !fcopyfile(in,out,NULL,COPYFILE_METADATA);
#else
    struct timespec ts[2]={st.st_atim,st.st_mtim};
    ok=ok && copy_attrs(in,out) && !fchmod(out,st.st_mode&0777) && !futimens(out,ts);
#endif
    struct stat staging;
    ok=ok && !fsync(out) && !fstat(in,&item) && confirmed(item,identity) &&
       !fstatat(from,src,&item,AT_SYMLINK_NOFOLLOW) && confirmed(item,identity) &&
       !fstat(out,&staging) && staging.st_size==st.st_size &&
       !fstatat(to,tmp,&item,AT_SYMLINK_NOFOLLOW) && same(staging,item) && local_file(item);
    if(!fstatat(journal,cancel,&item,AT_SYMLINK_NOFOLLOW)) { cancelled=1;ok=0; }
    ok=ok && exclusive(to,tmp,to,dst)==0;
    if (!ok && !fstat(out,&staging) && !fstatat(to,tmp,&item,AT_SYMLINK_NOFOLLOW) && same(staging,item)) unlinkat(to,tmp,0);
    if (cancelled) unlinkat(journal,cancel,0);
    unlinkat(journal,"copy-intent",0);
    copy_status(journal,id,ok?"Copied":cancelled?"Cancelled":"Failed",done,st.st_size);
    _exit(ok?0:1);
}
static void duplicate(int home,const char *path,int from,const char *src,int to,const char *dst,const char *op,const char *expected) {
    struct stat a,b,prior;
    check(fstatat(from,src,&prior,AT_SYMLINK_NOFOLLOW)==0 && local_file(prior));
    int in=openat(from,src,O_RDONLY|O_NOFOLLOW|O_NONBLOCK);
    // Plain copies use bounded memory. Do not increase archive limits.
    int plain=!strcmp(op,"duplicate");
    check(in>=0 && fstat(in,&a)==0 && local_file(a) && same(a,prior) && confirmed(a,expected) &&
          (plain || a.st_size<=16*1024*1024) && a.st_uid==geteuid() && !(a.st_mode&07000));
    struct stat existing;
    check(fstatat(to,dst,&existing,AT_SYMLINK_NOFOLLOW)<0 && errno==ENOENT);
    int journal=plain && a.st_size>32*1024*1024 ? state(home) : -1;
    char tmp[90]; snprintf(tmp,sizeof tmp,".workspace-copy-%ld",(long)getpid());
    int out=openat(to,tmp,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0600); check(out>=0);
    if (plain && a.st_size>32*1024*1024) {
        if (copy_worker(journal,path,in,out,a,to,tmp,from,src,dst,expected)) { puts("queued");return; }
        unlinkat(to,tmp,0);exit(1);
    }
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
    struct stat staging;
    check(!fstat(out,&staging) && !fstatat(to,tmp,&existing,AT_SYMLINK_NOFOLLOW) &&
          same(staging,existing) && local_file(existing));
    if (!ok || exclusive(to,tmp,to,dst)) { unlinkat(to,tmp,0); exit(1); }
    // Recursive copies invoke this helper many times in the same process.
    check(!close(in) && !close(out));
}
#ifdef __APPLE__
#ifdef __OBJC__
// File references bind the handoff to the reviewed object. Never substitute
// an unlink or private move if Foundation or Trash access is unavailable.
static int mac_trash_dir(int home,dev_t volume) {
    const char *base=getenv("HOME");
#ifndef WORKSPACE_TRASH_FIXTURE
    struct passwd *account=getpwuid(geteuid());
    check(account && account->pw_dir && base && !strcmp(account->pw_dir,base));
#endif
    char canonical[PATH_MAX];
    check(base && *base=='/' && realpath(base,canonical) && !strcmp(base,canonical));
    int trash=child(home,".Trash",0);
    struct stat st;
    struct statfs fs;
    check(!fstat(trash,&st) && st.st_uid==geteuid() && st.st_dev==volume &&
          !fstatfs(trash,&fs) && (fs.f_flags&MNT_LOCAL));
    return trash;
}
static void trash_stamp(char out[192],struct stat st) {
    // ctime changes on rename. Bind undo to the same lifetime and revision.
    snprintf(out,192," mactrash %u %lld %ld %lld %ld %lld\n",st.st_gen,
             (long long)st.st_birthtimespec.tv_sec,st.st_birthtimespec.tv_nsec,
             (long long)st.st_mtimespec.tv_sec,st.st_mtimespec.tv_nsec,
             (long long)st.st_size);
}
static void mac_restore(int home,int journal,const char *record,const char *original,
                        unsigned long long dev,unsigned long long ino,const char *stamp) {
    check(!strncmp(original,"Projects/",9) || !strncmp(original,"Downloads/",10));
    char dst[256],revision[192];
    int to=parent(home,original,dst);
    int from=mac_trash_dir(home,(dev_t)dev);
    DIR *dir=fdopendir(from); check(dir);
    // Foundation may append a suffix to resolve a collision. On explicit
    // undo only, check the recorded inode. No other item is opened or logged.
    struct dirent *entry;
    while ((entry=readdir(dir))) {
        if ((unsigned long long)entry->d_ino!=ino) continue;
        struct stat st,latest;
        check(!fstatat(from,entry->d_name,&st,AT_SYMLINK_NOFOLLOW) && local_file(st) &&
              st.st_uid==geteuid() && (unsigned long long)st.st_dev==dev &&
              (unsigned long long)st.st_ino==ino);
        trash_stamp(revision,st);
        check(!strcmp(stamp,revision) && !fstatat(from,entry->d_name,&latest,AT_SYMLINK_NOFOLLOW) &&
              same(st,latest) && local_file(latest));
        trash_stamp(revision,latest);
        check(!strcmp(stamp,revision) && !exclusive(from,entry->d_name,to,dst));
        check(!fstatat(to,dst,&latest,AT_SYMLINK_NOFOLLOW) && same(st,latest) &&
              !fsync(to) && !fsync(from) && !unlinkat(journal,record,0) && !fsync(journal));
        return;
    }
    exit(1);
}
static void mac_trash(int home,const char *relative,const char *identity) {
    check(!strncmp(relative,"Projects/",9) || !strncmp(relative,"Downloads/",10));
    char src[256],path[PATH_MAX],resolved[PATH_MAX],copy[501];
    int from=parent(home,relative,src);
    strcpy(copy,relative);
    char *p=copy;
    while (p) check(safe_component(strsep(&p,"/")));
    int n=snprintf(path,sizeof path,"%s/%s",getenv("HOME"),relative);
    struct stat initial,latest;
    check(n>0 && (size_t)n<sizeof path && realpath(path,resolved) && !strcmp(path,resolved) &&
          !fstatat(from,src,&initial,AT_SYMLINK_NOFOLLOW) && confirmed(initial,identity) &&
          local_file(initial) && initial.st_uid==geteuid() && !(initial.st_mode&07000));
    int held=openat(from,src,O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC);
    check(held>=0 && !fstat(held,&latest) && confirmed(latest,identity));
    int trash=mac_trash_dir(home,initial.st_dev);
    NSURL *url=[NSURL fileURLWithFileSystemRepresentation:path isDirectory:NO relativeToURL:nil];
    NSURL *ref=url.fileReferenceURL;
    NSNumber *cloud=nil,*alias=nil;
    check(ref && [ref getResourceValue:&cloud forKey:NSURLIsUbiquitousItemKey error:NULL] &&
          !cloud.boolValue && [ref getResourceValue:&alias forKey:NSURLIsAliasFileKey error:NULL] &&
          !alias.boolValue);
    const char *resolvedRef=ref.filePathURL.fileSystemRepresentation;
    check(resolvedRef && !lstat(resolvedRef,&latest) && confirmed(latest,identity));
    int journal=state(home);
    char record[40],stamp[192];
    unsigned char random[16];
    arc4random_buf(random,sizeof random);
    for (int i=0;i<16;i++) snprintf(record+2*i,3,"%02x",random[i]);
    strcpy(record+32,".log");
    trash_stamp(stamp,initial);
    int fd=openat(journal,record,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0600);
    check(fd>=0 && dprintf(fd,"%s\n\n%llu %llu%s",relative,(unsigned long long)initial.st_dev,
          (unsigned long long)initial.st_ino,stamp)>0 && !fsync(fd) && !fsync(journal));
    if (fstatat(from,src,&latest,AT_SYMLINK_NOFOLLOW) || !confirmed(latest,identity) ||
        lstat(path,&latest) || !confirmed(latest,identity) || !local_file(latest)) {
        unlinkat(journal,record,0);exit(1);
    }
#ifdef WORKSPACE_TRASH_FIXTURE
    // Test binaries contain no call to the real Trash API.
    const char *leaf="fixture-renamed.txt";
    int ok=!exclusive(from,src,trash,leaf);
#else
    NSURL *result=nil;
    int ok=[[NSFileManager defaultManager] trashItemAtURL:ref resultingItemURL:&result error:NULL];
    const char *leaf=result.lastPathComponent.fileSystemRepresentation;
#endif
    if (!ok) {
        if (!fstatat(from,src,&latest,AT_SYMLINK_NOFOLLOW) && same(initial,latest)) unlinkat(journal,record,0);
        exit(1);
    }
    check(leaf && !strchr(leaf,'/') && !fstatat(trash,leaf,&latest,AT_SYMLINK_NOFOLLOW) &&
          same(initial,latest) && local_file(latest));
    char revision[192]; trash_stamp(revision,latest);
    check(!strcmp(stamp,revision) && !fsync(from) && !fsync(trash));
}
#endif
// Explicit local previews. Never ask Finder to reveal an item, and do not
// launch the file itself as an executable or expand a URL or input string.
static void viewer(int home,const char *relative,const char *op,const char *identity) {
    char src[256],path[4096],resolved[4096];
    int from=parent(home,relative,src);
    struct stat st;
    int n=snprintf(path,sizeof path,"%s/%s",getenv("HOME"),relative);
    check(n>0 && (size_t)n<sizeof path && !fstatat(from,src,&st,AT_SYMLINK_NOFOLLOW) &&
        local_file(st) && st.st_uid==geteuid() && confirmed(st,identity));
    check(realpath(path,resolved) && !strcmp(path,resolved) && !lstat(path,&st) &&
        local_file(st) && confirmed(st,identity));
    if (!strcmp(op,"quicklook")) {
        pid_t pid=fork(); check(pid>=0);
        if (pid) return;
        int null=open("/dev/null",O_RDWR);
        if (null<0 || dup2(null,0)<0 || dup2(null,1)<0 || dup2(null,2)<0) _exit(1);
        setsid();
        execl("/usr/bin/qlmanage","qlmanage","-p",path,(char *)NULL);
    } else if (!strcmp(op,"preview"))
        execl("/usr/bin/open","open","-a","/System/Applications/Preview.app",path,(char *)NULL);
    else execl("/usr/bin/open","open","-e",path,(char *)NULL);
    _exit(1);
}
#else
// https://specifications.freedesktop.org/trash/latest/
// Only a same-device, default home Trash is supported. Do not attempt a
// copy-and-delete fallback or write to a custom location outside this home.
static int trash_child(int parent,const char *name,dev_t dev) {
    int fd=child(parent,name,1);
    struct stat st;
    check(!fstat(fd,&st) && st.st_dev==dev && st.st_uid==geteuid() && !(st.st_mode&077));
    return fd;
}
static void desktop_trash(int home,const char *relative,const char *identity) {
    const char *base=getenv("HOME"),*xdg=getenv("XDG_DATA_HOME");
    char src[256],path[4096],resolved[4096],data[4096],stamp[32];
    check(!strncmp(relative,"Projects/",9) || !strncmp(relative,"Downloads/",10));
    check(base && *base=='/' && realpath(base,resolved) && !strcmp(base,resolved));
    int size=snprintf(data,sizeof data,"%s/.local/share",base);
    check(size>0 && (size_t)size<sizeof data && (!xdg || !*xdg || !strcmp(xdg,data)));
    size=snprintf(path,sizeof path,"%s/%s",base,relative);
    check(size>0 && (size_t)size<sizeof path);
    int from=parent(home,relative,src);
    struct stat before,after;
    check(!fstatat(from,src,&before,AT_SYMLINK_NOFOLLOW) && confirmed(before,identity) &&
          before.st_uid==geteuid() && local_file(before));
    int share=child(child(home,".local",0),"share",0);
    // OverlayFS can report an upper device for files and the merged device
    // for directories. Compare directory devices, retain the file identity
    // checks on both sides and let RENAME_NOREPLACE reject cross-mount moves.
    struct stat parent_stat;
    check(!fstat(from,&parent_stat) && !fstat(share,&after) &&
          after.st_dev==parent_stat.st_dev && after.st_uid==geteuid());
    int dir=trash_child(share,"Trash",parent_stat.st_dev);
    int files=trash_child(dir,"files",parent_stat.st_dev),info=trash_child(dir,"info",parent_stat.st_dev);
    time_t now=time(NULL); struct tm tm;
    check(now!=(time_t)-1 && localtime_r(&now,&tm) &&
          strftime(stamp,sizeof stamp,"%Y-%m-%dT%H:%M:%S",&tm));
    char encoded[sizeof path*3]; size_t n=0;
    for (int i=0;path[i];i++) {
        unsigned char c=path[i];
        if ((c>='0' && c<='9') || (c>='a' && c<='z') || (c>='A' && c<='Z') || strchr("/-._~",c)) encoded[n++]=c;
        else { snprintf(encoded+n,4,"%%%02X",c);n+=3; }
    }
    encoded[n]=0;
    char name[256],record[256]; int fd=-1;
    for (int i=0;i<1000;i++) {
        if (i==0) snprintf(name,sizeof name,"%s",src);
        else check(snprintf(name,sizeof name,"%s.%d",src,i)<(int)sizeof name);
        check(snprintf(record,sizeof record,"%s.trashinfo",name)<(int)sizeof record);
        if (fstatat(files,name,&after,AT_SYMLINK_NOFOLLOW)==0) continue;
        check(errno==ENOENT);
        fd=openat(info,record,O_CREAT|O_EXCL|O_WRONLY|O_NOFOLLOW|O_CLOEXEC,0600);
        if (fd>=0) break;
        check(errno==EEXIST);
    }
    check(fd>=0);
    if (dprintf(fd,"[Trash Info]\nPath=%s\nDeletionDate=%s\n",encoded,stamp)<0 ||
        fsync(fd) || fsync(info) || fstatat(from,src,&after,AT_SYMLINK_NOFOLLOW) ||
        !confirmed(after,identity) || !local_file(after) || exclusive(from,src,files,name)) {
        unlinkat(info,record,0);exit(1);
    }
    check(!fstatat(files,name,&after,AT_SYMLINK_NOFOLLOW) && same(before,after) &&
        !fsync(files) && !fsync(from));
}
#endif
int main(int argc,char **argv) {
    umask(077);
    check(argc>1 && argc==(!strcmp(argv[1],"restore") ? 4 : 5));
    int home=open(getenv("HOME"),DIRFLAGS);check(home>=0);
    char src[256],dst[256];
    const char *op=argv[1],*a=argv[2],*b=argv[3];
#ifdef __APPLE__
#ifdef __OBJC__
    if (!strcmp(op,"desktoptrash")) {
        @autoreleasepool { mac_trash(home,a,argv[4]); }
        return 0;
    }
#endif
    if (!strcmp(op,"quicklook") || !strcmp(op,"preview") || !strcmp(op,"textedit")) {
        viewer(home,a,op,argv[4]);return 0;
    }
#else
    if (!strcmp(op,"desktoptrash")) { desktop_trash(home,a,argv[4]);return 0; }
#endif
    if (!strcmp(op,"copycheck") || !strcmp(op,"copyrecover")) {
        recover_copy(home,a,!strcmp(op,"copycheck")); return 0;
    }
    if (!strcmp(op,"mkdir")) {
        int to=parent(home,b,dst);
        struct stat actual;
        check(fstat(to,&actual)==0 && confirmed(actual,argv[4]));
        check(mkdirat(to,dst,0700)==0); return 0;
    }
    if (!strcmp(op,"duplicate") || !strcmp(op,"gzip") || !strcmp(op,"expand")) {
        int from=parent(home,a,src),to=parent(home,b,dst);
        duplicate(home,b,from,src,to,dst,op,argv[4]);return 0;
    }
    if (!strcmp(op,"copytree")) { copy_tree(home,a,b,argv[4]); return 0; }
    if (!strcmp(op,"inventory")) {
        int from=parent(home,a,src);
        char summary[64]; struct stat current;
        check(!fstatat(from,src,&current,AT_SYMLINK_NOFOLLOW) && confirmed(current,argv[4]));
        inventory(from,src,current,summary);
        puts(summary);
        return 0;
    }
    // Record a durable intent before each move. The journal also serves as
    // recoverable private trash. No user files are ever unlinked.
    int journal=state(home);
    int restore=!strcmp(op,"restore");
    int tree=!strcmp(op,"movetree") || !strcmp(op,"trashtree");
    int folder=!strcmp(op,"movedir") || !strcmp(op,"trashdir") || tree;
    int trash=!strcmp(op,"trash") || !strcmp(op,"trashdir") || !strcmp(op,"trashtree");
    check(restore || folder || trash || !strcmp(op,"move") || !strcmp(op,"batchmove"));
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
        check(local_file(data) && data.st_uid==geteuid() && !(data.st_mode&077));
        char log[1100];ssize_t n=read(fd,log,sizeof(log)-1);
        check(n>0 && n==data.st_size && !memchr(log,0,n));log[n]=0;
        char *p=log,*original=strsep(&p,"\n"),*current=strsep(&p,"\n");
        unsigned long long dev,ino;int end=0;
        check(p && sscanf(p,"%llu %llu%n",&dev,&ino,&end)==2);
#if defined(__APPLE__) && defined(__OBJC__)
        if (!strncmp(p+end," mactrash ",10)) {
            check(!*current);
            mac_restore(home,journal,record,original,dev,ino,p+end);
            return 0;
        }
#endif
        folder=!strcmp(p+end," dir\n");
        tree=!strncmp(p+end," tree ",6);
        check(folder || tree || !strcmp(p+end,"\n"));
        int to=parent(home,original,dst),from=journal;
        if (*current) from=parent(home,current,src);else strcpy(src,id);
        struct stat actual;
        check(fstatat(from,src,&actual,AT_SYMLINK_NOFOLLOW)==0 &&
              (tree || (folder ? empty_folder(from,src,actual) : local_file(actual))) &&
              dev==(unsigned long long)actual.st_dev && ino==(unsigned long long)actual.st_ino);
        if (tree) {
            char summary[64],expected[80]; inventory(from,src,actual,summary);
            snprintf(expected,sizeof expected," tree %s\n",summary);
            check(!strcmp(expected,p+end));
        }
        struct stat latest;
        check(!fstatat(from,src,&latest,AT_SYMLINK_NOFOLLOW) && same(actual,latest));
        check(exclusive(from,src,to,dst)==0);
        check(!fsync(to) && !fsync(from));
        unlinkat(journal,record,0); return 0;
    }
    int from=parent(home,a,src),to=journal;
    if(trash) strcpy(dst,id);else to=parent(home,b,dst);
    struct stat before,after;
    char summary[64],suffix[80];
    const char *expected=tree ? strsep(&argv[4],"/") : argv[4];
    check(fstatat(from,src,&before,AT_SYMLINK_NOFOLLOW)==0 && confirmed(before,expected) &&
          (tree || (folder ? empty_folder(from,src,before) : local_file(before))));
    if (tree) {
        inventory(from,src,before,summary);
        check(argv[4] && !strcmp(summary,argv[4]));
        snprintf(suffix,sizeof suffix," tree %s",summary);
    }
    int fd=openat(journal,record,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0600);check(fd>=0);
    check(dprintf(fd,"%s\n%s\n%llu %llu%s\n",a,trash?"":b,(unsigned long long)before.st_dev,(unsigned long long)before.st_ino,tree?suffix:folder?" dir":"")>0);
    check(fsync(fd)==0 && fsync(journal)==0);
    if (tree) {
        inventory(from,src,before,summary);
        if (strcmp(summary,argv[4])) { unlinkat(journal,record,0);return 1; }
    }
    if(fstatat(from,src,&after,AT_SYMLINK_NOFOLLOW) || !same(before,after) || !confirmed(after,expected) ||
       (!tree && !(folder ? empty_folder(from,src,after) : local_file(after))) ||
       exclusive(from,src,to,dst)) { unlinkat(journal,record,0);return 1; }
    check(fstatat(to,dst,&after,AT_SYMLINK_NOFOLLOW)==0 && same(before,after));
    check(!fsync(to) && !fsync(from));
    if (!strcmp(op,"batchmove")) puts(id);
    return 0;
}
