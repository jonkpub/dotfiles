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
#include <sys/attr.h>
#include <sys/acl.h>
#include <sys/mount.h>
#include <sys/xattr.h>
#ifdef __OBJC__
#import <Foundation/Foundation.h>
#include <pwd.h>
#endif
#else
#include <sys/xattr.h>
#include <sys/syscall.h>
#include <linux/fs.h>
#include <linux/magic.h>
#include <sys/vfs.h>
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
#ifdef WORKSPACE_TRANSFER_FIXTURE
static int injected(const char *point) {
    const char *fault=getenv("TRANSFER_STOP");
    return fault && !strcmp(fault,point);
}
static void interrupt_at(const char *point) {
    if (injected(point)) _exit(75);
}
#else
#define interrupt_at(point) ((void)0)
#endif

static int resident(struct stat st) {
#ifdef WORKSPACE_TRANSFER_FIXTURE
    const char *placeholder=getenv("PLACEHOLDER_INO");
    if (placeholder && strtoull(placeholder,NULL,10)==(unsigned long long)st.st_ino) return 0;
#endif
#ifdef __APPLE__
    return !(st.st_flags&SF_DATALESS);
#else
    (void)st;
    return 1;
#endif
}
static int local_file(struct stat st) {
    if (!resident(st)) return 0;
    return S_ISREG(st.st_mode) && st.st_nlink==1;
}
static int empty_folder(int parent,const char *name,struct stat expected) {
    if (!S_ISDIR(expected.st_mode) || expected.st_uid!=geteuid()) return 0;
    if (!resident(expected)) return 0;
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
struct inventory { unsigned long long checksum, staged, bytes; unsigned count; };
// Apply to every user-supplied path, including legacy receipt paths.
static int ordinary_name(const char *name) {
    static const char *suffix[]={".app",".bundle",".framework",".photoslibrary",".pkg",
        ".rtfd",".appex",".plugin",".xpc",".pages",".numbers",".key",".icloud",NULL};
    size_t n=strlen(name);
    if (!n || n>255 || *name=='.') return 0;
    for (int i=0;suffix[i];i++) {
        size_t m=strlen(suffix[i]);
        if (n>=m && !strcasecmp(name+n-m,suffix[i])) return 0;
    }
    return 1;
}
static int safe_component(const char *name) {
    char lower[256];
    size_t n=strlen(name);
    if (!ordinary_name(name)) return 0;
    for (size_t i=0;i<=n;i++) {
        unsigned char c=name[i];
        if (c && (c<32 || c==127)) return 0;
        lower[i]=(c>='A' && c<='Z') ? (char)(c+32) : (char)c;
    }
    const char *excluded[]={"node_modules","vendor","target","dist","build","generated",
        "secret","secrets","id_rsa","private","cache","__pycache__","venv","out","coverage",NULL};
    const char *parts[]={"credential","private.key",".generated.","password","token","api_key",
        "keychain","icloud",NULL};
    const char *ext[]={".pem",".p12",".pfx",".kdbx",NULL};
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
#define TRANSFER_BYTES (1024ULL*1024*1024)
#define TREE_BYTES (16ULL*1024*1024)
static void duplicate(int,const char *,const char *,int,const char *,int,const char *,const char *,const char *);
#ifndef __APPLE__
static int copy_attrs(int,int);
#endif
static void verify_metadata(int,int,struct stat,struct stat);
static int copy_metadata(int,int,struct stat);
static void metadata_budget(int);
static unsigned long long entry_stamp(struct stat folder,const char *item,struct stat st) {
#ifdef __APPLE__
    struct timespec changed=st.st_ctimespec;
#else
    struct timespec changed=st.st_ctim;
#endif
    // Order-independent change detection, separate from inode checks.
    char key[512];
    int len=snprintf(key,sizeof key,"%llu:%llu:%llu:%llu:%ld:%u:%s",
        (unsigned long long)folder.st_ino,(unsigned long long)st.st_ino,
        (unsigned long long)st.st_size,(unsigned long long)changed.tv_sec,
        (long)changed.tv_nsec,(unsigned)st.st_mode,item);
    check(len>0 && (size_t)len<sizeof key);
    unsigned long long h=14695981039346656037ULL;
    for (int i=0;i<len;i++) h=(h^(unsigned char)key[i])*1099511628211ULL;
    return h;
}
#ifndef __APPLE__
// OverlayFS can expose a backing device for a regular file. Conversely,
// bind mounts can have the same device as their parent. Compare mount IDs
// while both descriptors are pinned, and never fall back to st_dev.
static unsigned long long mount_id(int fd) {
#ifdef STATX_MNT_ID
    struct statx sx;
    check(!statx(fd,"",AT_EMPTY_PATH|AT_SYMLINK_NOFOLLOW,STATX_MNT_ID,&sx) &&
          (sx.stx_mask&STATX_MNT_ID));
#ifdef WORKSPACE_TRANSFER_FIXTURE
    check(!injected("no-mount-id"));
#endif
    return sx.stx_mnt_id;
#else
    (void)fd;
    exit(1);
#endif
}
#endif
static void tree_entry(int dir,const char *name,struct stat folder,struct stat entry) {
#ifdef __APPLE__
    (void)dir;(void)name;
    check(folder.st_dev==entry.st_dev);
#else
    (void)folder;
    int probe=openat(dir,name,O_PATH|O_NOFOLLOW|O_CLOEXEC);
    struct stat actual;
    check(probe>=0 && !fstat(probe,&actual) && same(actual,entry));
    unsigned long long mount=mount_id(probe);
#ifdef WORKSPACE_TRANSFER_FIXTURE
    if (injected("child-mount") && S_ISREG(actual.st_mode)) mount=mount_id(dir)^1;
#endif
    check(mount==mount_id(dir));
    close(probe);
#endif
}
static void inventory_dir(int parent,const char *name,struct stat expected,
                          struct inventory *tree,unsigned depth,size_t length,int target) {
    check(depth<=32 && S_ISDIR(expected.st_mode) && expected.st_uid==geteuid());
    check(resident(expected));
    int fd=openat(parent,name,DIRFLAGS);
    struct stat actual;
    check(fd>=0 && fstat(fd,&actual)==0 && same(actual,expected));
#ifndef __APPLE__
    check(mount_id(parent)==mount_id(fd));
    if (target>=0) check(mount_id(fd)==mount_id(target));
#endif
    struct stat destination={0};
    if (target>=0) {
        check(!(expected.st_mode&07000) && !fstat(target,&destination));
        metadata_budget(fd);
    }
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
        check(!fstatat(fd,item,&st,AT_SYMLINK_NOFOLLOW) &&
              st.st_uid==geteuid() && (S_ISDIR(st.st_mode) || local_file(st)));
        tree_entry(fd,item,expected,st);
        tree->checksum+=entry_stamp(expected,item,st);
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
                duplicate(-1,NULL,NULL,fd,item,target,item,"duplicate",identity);
            }
        }
        if (target>=0) {
            struct stat copied;
            check(!fstatat(target,item,&copied,AT_SYMLINK_NOFOLLOW) &&
                  copied.st_mode==st.st_mode);
            tree_entry(target,item,destination,copied);
            tree->staged+=entry_stamp(destination,item,copied);
        }
    }
    if (target>=0) {
        check(copy_metadata(fd,target,expected));
        check(!fsync(target) && !fstat(target,&actual));
        verify_metadata(fd,target,expected,actual);
    }
    char identity[96];identity_of(expected,identity);
    check(!fstatat(parent,name,&actual,AT_SYMLINK_NOFOLLOW) && confirmed(actual,identity));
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
    struct stat before,after;
    check(!fstatat(parent,name,&before,AT_SYMLINK_NOFOLLOW) && S_ISDIR(before.st_mode) && resident(before));
    int fd=openat(parent,name,DIRFLAGS);
    check(fd>=0 && !fstat(fd,&after) && same(before,after) && resident(after));
    return fd;
}
static int journal_dir(int home,int create) {
    const char *parts[]={".local","share","workstation","file-ops"};
    int fd=home;
    for (int i=0;i<4;i++) {
        int next=child(fd,parts[i],create);
        if (fd!=home) close(fd);
        fd=next;
    }
    struct stat st;
    check(fstat(fd,&st)==0 && st.st_uid==geteuid() && !(st.st_mode&077));
    return fd;
}
// A receipt in a renamed journal is invisible to cancellation and recovery.
static void recheck_journal(int home,int journal) {
    int current=journal_dir(home,0);
    struct stat a,b;
    check(!fstat(current,&a) && !fstat(journal,&b) && same(a,b));
    close(current);
}
static int state(int home) {
    int fd=journal_dir(home,1);
    check(flock(fd,LOCK_EX|LOCK_NB)==0);
    return fd;
}
// Only old, unstamped private Trash receipts may restore these regular-file
// leaves. No exception for an ancestor, hidden name, nested package or link.
static int legacy_leaf(const char *name) {
    const char *ext=strrchr(name,'.');
    if (strlen(name)>255 || !ext || (strcasecmp(ext,".pkg") && strcasecmp(ext,".pages"))) return 0;
    char stem[256];strcpy(stem,name);stem[ext-name]=0;
    return safe_component(stem);
}
static int resolve_parent(int home,const char *path,char *name,int legacy) {
    char tmp[501]; check(path && strlen(path)<=500 && !strpbrk(path,"\r\n\t"));
    legacy=legacy && (!strncmp(path,"Projects/",9) || !strncmp(path,"Downloads/",10));
    strcpy(tmp,path);
    char *p=tmp,*root=strsep(&p,"/");
    check(!strcmp(root,"Projects")||!strcmp(root,"Documents")||!strcmp(root,"Downloads")||
          !strcmp(root,"Desktop")||!strcmp(root,"Pictures"));
    int fd=child(home,root,0);
    while (p) {
        char *part=strsep(&p,"/");
        check(ordinary_name(part) || (legacy && !p && legacy_leaf(part)));
        if (!p) { strcpy(name,part); return fd; }
        int next=child(fd,part,0);close(fd);fd=next;
    }
    exit(1);
}
static int parent(int home,const char *path,char *name) {
    return resolve_parent(home,path,name,0);
}
static void recheck_location(int home,const char *path,int held,int legacy) {
    char leaf[256];
    int current=resolve_parent(home,path,leaf,legacy);
    struct stat a,b;
    check(!fstat(current,&a) && !fstat(held,&b) && same(a,b));
    close(current);
}
static void recheck_parent(int home,const char *path,int held) {
    recheck_location(home,path,held,0);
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
#ifndef __APPLE__
    check(mount_id(journal)==mount_id(from) && mount_id(journal)==mount_id(to));
#endif
    snprintf(stage,sizeof stage,".folder-%ld",(long)getpid());
    check(!mkdirat(journal,stage,0700));
    int fd=openat(journal,stage,DIRFLAGS);
    check(fd>=0 && !fstat(fd,&staged) && staged.st_uid==geteuid());
    struct inventory copied={0};
    inventory_dir(from,leaf,source,&copied,0,0,fd);
    check(copied.count==tree.count && copied.bytes==tree.bytes && copied.checksum==tree.checksum);
    inventory(from,leaf,source,summary);
#ifdef WORKSPACE_TRANSFER_FIXTURE
    if (injected("extra-entry"))
        check(!symlinkat("outside",fd,"unexpected"));
#endif
    struct inventory published={0};
    check(!fstat(fd,&target) && same(staged,target));
    inventory_dir(journal,stage,target,&published,0,0,-1);
    check(published.count==tree.count && published.bytes==tree.bytes && published.checksum==copied.staged);
    recheck_journal(home,journal);
    recheck_parent(home,src,from);
    recheck_parent(home,dst,to);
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
// Cross-volume transfers are deliberately narrower than local renames. Do
// not probe content during preview. Only local, owned parents and bounded,
// single-link files qualify. No copy-and-unlink fallback, even on failure.
static int missing(int dir,const char *name) {
    struct stat st;
    return fstatat(dir,name,&st,AT_SYMLINK_NOFOLLOW)<0 && errno==ENOENT;
}
static void local_volume(int fd) {
    struct statfs fs;
    check(!fstatfs(fd,&fs));
#ifdef __APPLE__
    check((fs.f_flags&MNT_LOCAL) && !strcmp(fs.f_fstypename,"apfs"));
#else
    check(fs.f_type==EXT4_SUPER_MAGIC || fs.f_type==BTRFS_SUPER_MAGIC ||
          fs.f_type==XFS_SUPER_MAGIC || fs.f_type==TMPFS_MAGIC || fs.f_type==OVERLAYFS_SUPER_MAGIC);
#endif
}
static void transfer_path(const char *path) {
    char copy[501],*p=copy;
    check(strlen(path)<=500 && (!strncmp(path,"Projects/",9) || !strncmp(path,"Downloads/",10)));
    strcpy(copy,path);
    while (p) check(safe_component(strsep(&p,"/")));
}
static void owned_dir(int fd,struct stat *st) {
    local_volume(fd);
    check(!fstat(fd,st) && S_ISDIR(st->st_mode) && st->st_uid==geteuid() && !(st->st_mode&0022));
}
static void transfer_plan(int from,const char *src,int to,const char *dst,
                          const char *a,const char *b,char plan[300],int preview) {
    struct stat l,r,file;
    check(!fstat(from,&l) && !fstat(to,&r) &&
          !fstatat(from,src,&file,AT_SYMLINK_NOFOLLOW) && resident(file));
#ifndef WORKSPACE_TRANSFER_FIXTURE
    if (l.st_dev==r.st_dev) { check(preview);puts("same");exit(0); }
#else
    (void)preview;
#endif
    transfer_path(a);transfer_path(b);
#ifdef __APPLE__
    check(!file.st_flags);
#endif
    owned_dir(from,&l);owned_dir(to,&r);
    check(!same(l,r) && !strcmp(src,dst) && missing(to,dst) &&
          local_file(file) &&
          file.st_uid==geteuid() && !(file.st_mode&07000) && file.st_size>=0 &&
          (unsigned long long)file.st_size<=TRANSFER_BYTES);
    char x[96],y[96],z[96];
    identity_of(file,x);identity_of(l,y);identity_of(r,z);
    snprintf(plan,300,"%s/%s/%s",x,y,z);
}
#ifdef __APPLE__
static char *acl_text(int fd) {
    errno=0;
    acl_t acl=acl_get_fd_np(fd,ACL_TYPE_EXTENDED);
    if (!acl) { check(errno==ENOENT);return NULL; }
    char *text=acl_to_text(acl,NULL);
    check(text);
    acl_free(acl);
    return text;
}
#define attr_list(fd,p,n) flistxattr(fd,p,n,0)
#define attr_read(fd,key,p,n) fgetxattr(fd,key,p,n,0,0)
#else
#define attr_list flistxattr
#define attr_read fgetxattr
#endif

// Reject unsupported metadata before copyfile can materialize a large fork.
static void metadata_budget(int fd) {
#ifdef __APPLE__
    // Do not set immutable or append-only flags on an unpublished stage.
    struct stat st;
    check(!fstat(fd,&st) && !(st.st_flags&(UF_IMMUTABLE|SF_IMMUTABLE|UF_APPEND|SF_APPEND)));
#endif
    static char keys[65536];
    ssize_t n=attr_list(fd,keys,sizeof keys);
    check(n>=0);
    size_t total=0;
    for (char *k=keys;k<keys+n;k+=strlen(k)+1) {
#ifndef __APPLE__
        check(!strncmp(k,"user.",5));
#endif
        ssize_t bytes=attr_read(fd,k,NULL,0);
        check(bytes>=0 && bytes<=65536 && (total+=(size_t)bytes)<=1024*1024);
    }
}
static void verify_attrs(int in,int out) {
    static char keys[65536],left[65536],right[65536];
    ssize_t n=attr_list(in,keys,sizeof keys);
    check(n>=0 && attr_list(out,NULL,0)==n);
    size_t total=0;
    for (char *k=keys;k<keys+n;k+=strlen(k)+1) {
        ssize_t bytes=attr_read(in,k,left,sizeof left);
        check(bytes>=0 && (total+=(size_t)bytes)<=1024*1024 &&
              attr_read(out,k,right,sizeof right)==bytes && !memcmp(left,right,(size_t)bytes));
    }
#ifdef __APPLE__
    char *x=acl_text(in),*y=acl_text(out);
    check((!x && !y) || (x && y && !strcmp(x,y)));
    if (x) acl_free(x);
    if (y) acl_free(y);
#endif
}
static struct stat transfer_stat(int fd) {
    struct stat st;
    check(!fstat(fd,&st) && local_file(st) && st.st_uid==geteuid() &&
          !(st.st_mode&07000) && st.st_size>=0 && (unsigned long long)st.st_size<=TRANSFER_BYTES);
#ifdef __APPLE__
    check(!st.st_flags);
#endif
    return st;
}
static struct timespec modified(struct stat st) {
#ifdef __APPLE__
    return st.st_mtimespec;
#else
    return st.st_mtim;
#endif
}
static int equal_time(struct timespec x,struct timespec y) {
    return x.tv_sec==y.tv_sec && x.tv_nsec==y.tv_nsec;
}
// Check the descriptor and its binding after each potentially slow operation.
static void bound(int dir,const char *name,struct stat expected) {
    struct stat actual;
    char id[96];identity_of(expected,id);
    check(!fstatat(dir,name,&actual,AT_SYMLINK_NOFOLLOW) && confirmed(actual,id) && local_file(actual));
}
static void bound_record(int home,int journal,const char *name,struct stat expected) {
    recheck_journal(home,journal);
    bound(journal,name,expected);
}
static int open_item(int dir,const char *name) {
    struct stat st;
    check(!fstatat(dir,name,&st,AT_SYMLINK_NOFOLLOW) && local_file(st) && st.st_uid==geteuid());
#ifndef __APPLE__
    // Refuse a file bind-mounted from a provider before opening for data.
    int probe=openat(dir,name,O_PATH|O_NOFOLLOW|O_CLOEXEC);
    check(probe>=0 && same(st,transfer_stat(probe)));
    local_volume(probe);
    close(probe);
#endif
    int fd=openat(dir,name,O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC);
    check(fd>=0 && same(st,transfer_stat(fd)));
    local_volume(fd);
    return fd;
}
static void verify_metadata(int in,int out,struct stat a,struct stat b) {
    check(a.st_mode==b.st_mode && a.st_uid==b.st_uid && a.st_gid==b.st_gid &&
          equal_time(modified(a),modified(b)));
#ifdef __APPLE__
    check(a.st_flags==b.st_flags && equal_time(a.st_birthtimespec,b.st_birthtimespec));
#endif
    verify_attrs(in,out);
}
struct transfer_job;
static void undo_progress(struct transfer_job *job,off_t done);
static int verify_copy(int in,int out,struct stat a,struct stat b,int journal,const char *cancel,
                       struct transfer_job *job) {
    check(a.st_size==b.st_size);
    verify_metadata(in,out,a,b);
    char x[65536],y[65536];
    for (off_t offset=0;offset<a.st_size;) {
        if (cancel && !(offset%(1024*1024)) && !missing(journal,cancel)) return 0;
        ssize_t len=a.st_size-offset;
        if (len>(ssize_t)sizeof x) len=sizeof x;
        check(pread(in,x,len,offset)==len && pread(out,y,len,offset)==len && !memcmp(x,y,len));
        offset+=len;
        if (job && (!(offset%TREE_BYTES) || offset==a.st_size)) undo_progress(job,offset);
    }
    return 1;
}
static void verify_pair(int in,int out,struct stat a,struct stat b) {
    check(verify_copy(in,out,a,b,-1,NULL,NULL));
}
static int copy_metadata(int in,int out,struct stat st) {
#ifdef __APPLE__
    if (fcopyfile(in,out,NULL,COPYFILE_METADATA)) return 0;
    struct attrlist attrs={.bitmapcount=ATTR_BIT_MAP_COUNT,.commonattr=ATTR_CMN_CRTIME};
    if (fsetattrlist(out,&attrs,&st.st_birthtimespec,sizeof st.st_birthtimespec,0)) return 0;
    struct timespec times[2]={st.st_atimespec,st.st_mtimespec};
#else
    if (!copy_attrs(in,out) || fchmod(out,st.st_mode&0777)) return 0;
    struct timespec times[2]={st.st_atim,st.st_mtim};
#endif
    return !futimens(out,times);
}
// Large copies run outside the service request loop. One advisory lock per
// user, private status without paths and cancellation scoped to the job ID.
static int worker_status(int journal,const char *id,const char *phase,off_t done,off_t total,const char *receipt_id) {
    char name[64];
    snprintf(name,sizeof name,".copy-%s",id);
    int fd=openat(journal,name,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0600);
    if (fd<0) return 0;
    int ok=dprintf(fd,"%s\n%s\n%lld / %lld bytes%s%s",phase,id,
                   (long long)done,(long long)total,receipt_id?"\n":"",receipt_id?receipt_id:"")>0;
    if (close(fd) || !ok || renameat(journal,name,journal,"copy-status")) {
        unlinkat(journal,name,0);
        return 0;
    }
    return 1;
}
static void copy_status(int journal,const char *id,const char *phase,off_t done,off_t total) {
    worker_status(journal,id,phase,done,total,NULL);
}
static int worker_lock(int journal) {
    int lock=openat(journal,"copy-lock",O_CREAT|O_RDWR|O_NOFOLLOW|O_NONBLOCK,0600);
    struct stat ls;
    return lock>=0 && !fstat(lock,&ls) && local_file(ls) && ls.st_uid==geteuid() &&
           !flock(lock,LOCK_EX|LOCK_NB);
}
static void detach_worker(void) {
    int devnull=open("/dev/null",O_RDWR);
    if (devnull<0 || dup2(devnull,0)<0 || dup2(devnull,1)<0 || dup2(devnull,2)<0) _exit(1);
    setsid();
}
static void random_id(char id[33]) {
    unsigned char bytes[16];
    int rnd=open("/dev/urandom",O_RDONLY|O_NOFOLLOW);
    check(rnd>=0 && read(rnd,bytes,sizeof bytes)==sizeof bytes);
    close(rnd);
    for (int i=0;i<16;i++) snprintf(id+2*i,3,"%02x",bytes[i]);
}
// Each attempt gets a fresh cancellation ID, including retries of one receipt.
// Keep copy-lock across fork and all verification passes. The journal lock is
// needed only for transitions, never while streaming a large file.
struct transfer_job {
    int journal;
    const char *receipt_id,*phase;
    char id[33],cancel[64];
    off_t total,done;
};
static void progress(struct transfer_job *job,const char *phase,off_t done) {
    job->done=done;
    if (job->receipt_id)
        check(worker_status(job->journal,job->id,phase,done,job->total,job->receipt_id));
}
static void undo_progress(struct transfer_job *job,off_t done) {
    if (job->receipt_id && !strcmp(job->phase,"Undoing")) progress(job,job->phase,done);
}
static void begin_job(struct transfer_job *job,int journal,const char *id,off_t size,const char *phase) {
    if ((unsigned long long)size<=TREE_BYTES) return;
    check(missing(journal,"copy-intent") && worker_lock(journal));
    job->journal=journal;job->receipt_id=id;job->total=size;job->phase=phase;
    random_id(job->id);
    snprintf(job->cancel,sizeof job->cancel,"cancel-%s",job->id);
    progress(job,phase,0);
    check(!flock(journal,LOCK_UN));
    pid_t pid=fork();
    check(pid>=0);
    if (pid>0) { puts("queued");exit(0); }
    detach_worker();
}
static void cancelled(struct transfer_job *job) {
    progress(job,"Cancelled",job->done);
    exit(1);
}
static void verify_job(struct transfer_job *job,int in,int out,struct stat a,struct stat b) {
    if (!verify_copy(in,out,a,b,job->journal,job->receipt_id?job->cancel:NULL,job)) cancelled(job);
}
// Serialize the last cancel check with copycancel. Finishing is published
// before releasing the journal lock, so late requests cannot be accepted.
static void commit_job(struct transfer_job *job) {
    if (!job->receipt_id) return;
#ifdef WORKSPACE_TRANSFER_FIXTURE
    if (injected("transfer-pause")) {
        char resume;
        int gate=openat(job->journal,"test-gate",O_RDONLY|O_NOFOLLOW);
        check(gate>=0 && read(gate,&resume,1)==1);
        close(gate);
    }
#endif
    check(!flock(job->journal,LOCK_EX));
    if (!missing(job->journal,job->cancel)) cancelled(job);
    progress(job,"Finishing",job->total);
    check(!flock(job->journal,LOCK_UN));
}
static void stage_data(int in,int out,struct stat st,struct transfer_job *job) {
    char data[65536];
    for (off_t left=st.st_size;left>0;) {
        if (job && job->receipt_id && !((st.st_size-left)%(1024*1024))) {
            if (!missing(job->journal,job->cancel)) cancelled(job);
            if (left!=st.st_size && !((st.st_size-left)%TREE_BYTES))
                progress(job,job->phase,st.st_size-left);
        }
        ssize_t len=left>(off_t)sizeof data ? (ssize_t)sizeof data : left;
        check(read(in,data,len)==len);
#ifdef WORKSPACE_TRANSFER_FIXTURE
        if (injected("full")) { errno=ENOSPC;exit(1); }
        if (injected("corrupt")) data[0]^=1;
#endif
        check(write(out,data,len)==len);
        left-=len;
        interrupt_at("writing");
    }
    check(copy_metadata(in,out,st) && !fsync(out));
}
// Birth and modification times survive a rename; ctime does not. Bind both
// private directories too, so a replaced parent or remount fails closed.
static void revision(int fd,char stamp[196]) {
    struct stat st=transfer_stat(fd);
    struct timespec m=modified(st);
#ifdef __APPLE__
    struct timespec birth=st.st_birthtimespec;
#else
    struct statx sx;
    check(!statx(fd,"",AT_EMPTY_PATH,STATX_BTIME,&sx) && (sx.stx_mask&STATX_BTIME));
    struct timespec birth={sx.stx_btime.tv_sec,sx.stx_btime.tv_nsec};
#endif
    snprintf(stamp,196,"%llu:%llu:%lld:%ld:%lld:%ld:%lld:%u:%u",
             (unsigned long long)st.st_dev,(unsigned long long)st.st_ino,
             (long long)birth.tv_sec,birth.tv_nsec,(long long)m.tv_sec,m.tv_nsec,
             (long long)st.st_size,(unsigned)st.st_mode,(unsigned)st.st_gid);
}
struct transfer {
    int from,to,hold,stage;
    char src[256],dst[256],hidden[64];
    struct stat l,r;
};
// Mode bits alone do not rule out inherited access on macOS. Reject
// inherited ACLs on holding directories before placing any data in them.
static void private_dir(int fd) {
    struct stat st;
    owned_dir(fd,&st);
    check(!(st.st_mode&077));
#ifdef __APPLE__
    errno=0;
    acl_t acl=acl_get_fd_np(fd,ACL_TYPE_EXTENDED);
    if (!acl) { check(errno==ENOENT);return; }
    acl_entry_t entry;
    errno=0;
    check(acl_get_entry(acl,ACL_FIRST_ENTRY,&entry)<0 && errno==EINVAL);
    acl_free(acl);
#else
    check(flistxattr(fd,NULL,0)==0);
#endif
}
static void transfer_dirs(struct transfer *t,const char *id,int create) {
    snprintf(t->hidden,sizeof t->hidden,".workspace-transfer-%s",id);
    int dirs[]={t->from,t->to};
    int *children[]={&t->hold,&t->stage};
    for (int i=0;i<2;i++) {
        if (create) check(!mkdirat(dirs[i],t->hidden,0700) && !fsync(dirs[i]));
        int fd=child(dirs[i],t->hidden,0);
        private_dir(fd);
        *children[i]=fd;
    }
    owned_dir(t->hold,&t->l);
    owned_dir(t->stage,&t->r);
    check(!same(t->l,t->r));
}
static void recheck_dirs(int home,struct transfer *t,const char *a,const char *b) {
    char leaf[256];
    struct stat l,r,x,y;
    int from=parent(home,a,leaf),to=parent(home,b,leaf);
    owned_dir(from,&l);owned_dir(to,&r);
    private_dir(t->hold);private_dir(t->stage);
    check(!fstat(t->from,&x) && same(l,x) && !fstat(t->to,&y) && same(r,y) &&
          !fstatat(from,t->hidden,&x,AT_SYMLINK_NOFOLLOW) && same(t->l,x) &&
          !fstatat(to,t->hidden,&y,AT_SYMLINK_NOFOLLOW) && same(t->r,y));
    close(from);close(to);
}
static void receipt(struct transfer *t,int in,int out,char text[600]) {
    char x[196],y[196];
    revision(in,x);revision(out,y);
    struct stat from,to;
    owned_dir(t->from,&from);owned_dir(t->to,&to);
    snprintf(text,600,"transfer1 %llu:%llu %llu:%llu %llu:%llu %llu:%llu %s %s\n",
             (unsigned long long)from.st_dev,(unsigned long long)from.st_ino,
             (unsigned long long)to.st_dev,(unsigned long long)to.st_ino,
             (unsigned long long)t->l.st_dev,(unsigned long long)t->l.st_ino,
             (unsigned long long)t->r.st_dev,(unsigned long long)t->r.st_ino,x,y);
}
// A short write, ENOSPC or interruption must never expose a partial receipt
// as an undo action or permanently occupy the single copy-intent slot.
static void save_record(int journal,const char *name,const char *text,int n) {
    char tmp[64];
    snprintf(tmp,sizeof tmp,".writing-%ld",(long)getpid());
    int fd=openat(journal,tmp,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0600);
    check(fd>=0 && n>0 && n<1700);
#ifdef WORKSPACE_TRANSFER_FIXTURE
    if (injected("short-record")) { check(write(fd,text,1)==1); _exit(75); }
#endif
    check(write(fd,text,n)==n && !fsync(fd) && !close(fd) &&
          !exclusive(journal,tmp,journal,name) && !fsync(journal));
}
static void save_intent(int journal,const char *name,const char *a,const char *b,const char *text) {
    char record[1700];
    int n=snprintf(record,sizeof record,"%s\n%s\n%s",a,b,text);
    save_record(journal,name,record,n);
}
static void transfer_file(int home,const char *a,const char *b,const char *expected,int preview) {
    struct transfer t;
    t.from=parent(home,a,t.src);t.to=parent(home,b,t.dst);
    char plan[300];
    transfer_plan(t.from,t.src,t.to,t.dst,a,b,plan,preview);
    if (preview) { puts(plan);return; }
    int journal=state(home);
    check(!strcmp(plan,expected));
    int in=open_item(t.from,t.src);
    struct stat src=transfer_stat(in);
    char identity[96];identity_of(src,identity);
    check(!strncmp(plan,identity,strlen(identity)) && plan[strlen(identity)]=='/');
    char id[33],log[48],pending[48],text[600];
    random_id(id);
    struct transfer_job job={0};
    begin_job(&job,journal,id,src.st_size,"Moving");
    recheck_parent(home,a,t.from);recheck_parent(home,b,t.to);
    snprintf(log,sizeof log,"%s.log",id);
    snprintf(pending,sizeof pending,"%s.pending",id);
    transfer_plan(t.from,t.src,t.to,t.dst,a,b,plan,0);
    check(!strcmp(plan,expected));
    metadata_budget(in);
    save_intent(journal,pending,a,b,"staging\n");
    transfer_dirs(&t,id,1);
    int out=openat(t.stage,"copy",O_RDWR|O_CREAT|O_EXCL|O_NOFOLLOW,0600);
    check(out>=0);
    stage_data(in,out,src,&job);
    progress(&job,"Verifying",src.st_size);
    struct stat copy=transfer_stat(out);
    verify_job(&job,in,out,src,copy);
    bound(t.from,t.src,src);bound(t.stage,"copy",copy);
    check(!fsync(t.stage));
    receipt(&t,in,out,text);
    save_intent(journal,log,a,b,text);
    struct stat record;
    check(!fstatat(journal,log,&record,AT_SYMLINK_NOFOLLOW));
    interrupt_at("staged");
    commit_job(&job);
    recheck_dirs(home,&t,a,b);
    bound_record(home,journal,log,record);
    bound(t.from,t.src,src);bound(t.stage,"copy",copy);
    check(!exclusive(t.stage,"copy",t.to,t.dst) && !fsync(t.to) && !fsync(t.stage));
    interrupt_at("published");
    struct stat published=transfer_stat(out);
    verify_pair(in,out,src,published);
    recheck_dirs(home,&t,a,b);
    bound_record(home,journal,log,record);
    bound(t.to,t.dst,published);bound(t.from,t.src,src);
    check(!exclusive(t.from,t.src,t.hold,"original") && !fsync(t.hold) && !fsync(t.from));
    interrupt_at("held");
    struct stat held=transfer_stat(in);
    verify_pair(in,out,held,published);
    recheck_dirs(home,&t,a,b);
    bound_record(home,journal,log,record);
    bound(t.hold,"original",held);bound(t.to,t.dst,published);
    progress(&job,"Moved",src.st_size);
    puts("retained");
}
// Infer progress from both pairs of exclusive names. Restore the original
// first; a crash at any boundary leaves at least one complete visible file.
static void undo_transfer(int home,int journal,const char *id,const char *log,
                          const char *a,const char *b,const char *stamp,struct stat record) {
    transfer_path(a);transfer_path(b);
    struct transfer t;
    t.from=parent(home,a,t.src);t.to=parent(home,b,t.dst);
    check(!strcmp(t.src,t.dst));
    transfer_dirs(&t,id,0);
    int held=!missing(t.hold,"original"),published=missing(t.stage,"copy");
    if (held) check(missing(t.from,t.src));
    int in=open_item(held?t.hold:t.from,held?"original":t.src);
    int out=open_item(published?t.to:t.stage,published?t.dst:"copy");
    struct stat x=transfer_stat(in),y=transfer_stat(out);
    char text[600];receipt(&t,in,out,text);
    check(!strcmp(text,stamp));
    struct transfer_job job={0};
    begin_job(&job,journal,id,x.st_size,"Undoing");
    verify_job(&job,in,out,x,y);
    commit_job(&job);
    recheck_dirs(home,&t,a,b);
    bound_record(home,journal,log,record);
    bound(published?t.to:t.stage,published?t.dst:"copy",y);
    bound(held?t.hold:t.from,held?"original":t.src,x);
    if (held) {
        check(!exclusive(t.hold,"original",t.from,t.src));
        x=transfer_stat(in);
    }
    check(!fsync(t.from) && !fsync(t.hold));
    interrupt_at("restored");
    if (published) {
        verify_pair(in,out,x,y);
        recheck_dirs(home,&t,a,b);
        bound_record(home,journal,log,record);
        bound(t.from,t.src,x);bound(t.to,t.dst,y);
        check(!exclusive(t.to,t.dst,t.stage,"copy"));
    }
    check(!fsync(t.stage) && !fsync(t.to));
    interrupt_at("parked");
    recheck_dirs(home,&t,a,b);
    bound(t.from,t.src,x);bound(t.stage,"copy",transfer_stat(out));
    bound_record(home,journal,log,record);
    char done[48];snprintf(done,sizeof done,"%s.undone",id);
    check(!exclusive(journal,log,journal,done) && !fsync(journal));
    progress(&job,"Restored",x.st_size);
    puts("retained");
}
// A terminated worker can leave an unpublished temporary file. Recovery is
// explicit and parks the recorded scratch inode without deleting any data.
static void recover_copy(int home,const char *id,const char *op) {
    int preview=!strcmp(op,"copycheck"),cancel=!strcmp(op,"copycancel");
    check(strlen(id)==32 && strspn(id,"0123456789abcdef")==32);
    int journal=state(home);
    int lock=openat(journal,"copy-lock",O_RDWR|O_NOFOLLOW|O_NONBLOCK);
    struct stat st;
    check(lock>=0 && !fstat(lock,&st) && local_file(st) && st.st_uid==geteuid());
    int transfer=missing(journal,"copy-intent");
    int fd=openat(journal,transfer?"copy-status":"copy-intent",O_RDONLY|O_NOFOLLOW|O_NONBLOCK);
    check(fd>=0 && !fstat(fd,&st) && local_file(st) && st.st_uid==geteuid() && !(st.st_mode&077));
    struct stat intent=st;
    char record[800];ssize_t n=read(fd,record,sizeof record-1);
    check(n>0 && st.st_size==n && !memchr(record,0,n));record[n]=0;
    char *p=record,*job=strsep(&p,"\n"),*path=strsep(&p,"\n"),*tmp=strsep(&p,"\n");
    unsigned long long dev=0,ino=0;
    if (transfer) {
        // A four-line status binds a transfer attempt to its durable receipt.
        // A dead worker needs no scratch rename: staging is already private.
        check((preview || cancel) && p && strlen(p)==32 && strspn(p,"0123456789abcdef")==32 &&
              !strcmp(path,id) && (!strcmp(job,"Moving") || !strcmp(job,"Undoing") ||
              !strcmp(job,"Verifying") || (preview && !strcmp(job,"Finishing"))));
    } else {
        check(p && !strcmp(job,id) && !strncmp(tmp,".workspace-copy-",16) &&
              strlen(tmp)>16 && strspn(tmp+16,"0123456789")==strlen(tmp+16));
        int end=0;
        check(sscanf(p,"%llu %llu%n",&dev,&ino,&end)==2 && !p[end]);
    }
    // The worker must take this same journal lock for its final cancel
    // check and rename. An accepted request cannot race publication.
    if (flock(lock,LOCK_EX|LOCK_NB)) {
        check(errno==EWOULDBLOCK && (preview || cancel));
        if (cancel) {
            char marker[64];snprintf(marker,sizeof marker,"cancel-%s",id);
            int signal=openat(journal,marker,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0600);
            check(signal>=0 && !close(signal));
        }
        puts("running");return;
    }
    check(!cancel);
    if (transfer) { puts("stopped");return; }
    char dst[256],park[80]; int to=parent(home,path,dst);
    snprintf(park,sizeof park,".workspace-interrupted-%s",id);
    // A crash after publication or parking can leave the old PID-based
    // scratch name free for reuse. Locate the recorded file by identity.
    const char *names[]={dst,park,tmp};
    int found=0;
    for (;found<3;found++) {
        if (fstatat(to,names[found],&st,AT_SYMLINK_NOFOLLOW)) {
            check(errno==ENOENT);
            continue;
        }
        if (dev==(unsigned long long)st.st_dev && ino==(unsigned long long)st.st_ino) break;
    }
    int staged=found==2,published=found==0;
    check(found<3 && local_file(st) && st.st_uid==geteuid() && (!staged || missing(to,park)));
    if (preview) { puts("interrupted");return; }
    recheck_parent(home,path,to);
    bound_record(home,journal,"copy-intent",intent);
    bound(to,names[found],st);
    if (staged) {
        check(!exclusive(to,tmp,to,park));
        struct stat after;
        check(!fstatat(to,park,&after,AT_SYMLINK_NOFOLLOW) && same(after,st));
    }
    check(!fsync(to));
    if (published) copy_status(journal,id,"Copied",st.st_size,st.st_size);
    else copy_status(journal,id,"Interrupted • scratch retained",0,0);
    bound_record(home,journal,"copy-intent",intent);
    check(!unlinkat(journal,"copy-intent",0) && !fsync(journal));
}
static int copy_worker(int home,int journal,const char *source,const char *path,int in,int out,struct stat st,int to,const char *tmp,
                       int from,const char *src,const char *dst,const char *identity) {
    struct stat ls;
    char id[33],cancel[64];
    random_id(id);
    snprintf(cancel,sizeof cancel,"cancel-%s",id);
    char record[1700];
    check(!fstat(out,&ls) && !fsync(to));
    int len=snprintf(record,sizeof record,"%s\n%s\n%s\n%llu %llu",id,path,tmp,
                     (unsigned long long)ls.st_dev,(unsigned long long)ls.st_ino);
    save_record(journal,"copy-intent",record,len);
    struct stat intent;
    check(!fstatat(journal,"copy-intent",&intent,AT_SYMLINK_NOFOLLOW));
    copy_status(journal,id,"Copying",0,st.st_size);
    if (flock(journal,LOCK_UN)) return 0;
    interrupt_at("copy-intent");
#ifdef WORKSPACE_TRANSFER_FIXTURE
    int synchronous=injected("before-publish") || injected("copy-published");
    pid_t pid=synchronous ? 0 : fork();
#else
    pid_t pid=fork();
#endif
    if (pid<0) { copy_status(journal,id,"Failed",0,st.st_size); return 0; }
    if (pid>0) return 1;
#ifdef WORKSPACE_TRANSFER_FIXTURE
    if (!synchronous)
#endif
    detach_worker();
    off_t done=0,last=0;
    int ok=1,cancelled=0;
    static char buf[1024*1024];
    struct stat item;
    while (done<st.st_size) {
        if (!missing(journal,cancel)) { cancelled=1;ok=0;break; }
        off_t remaining=st.st_size-done;
        ssize_t n=read(in,buf,remaining<(off_t)sizeof buf ? (size_t)remaining : sizeof buf);
        if(n<=0 || write(out,buf,(size_t)n)!=n) { ok=0;break; }
        done+=n;
        if (done-last>=16*1024*1024) {
            copy_status(journal,id,"Copying",done,st.st_size);
            last=done;
        }
    }
    ok=ok && copy_metadata(in,out,st);
    struct stat staging;
    ok=ok && !fsync(out) && !fstat(in,&item) && confirmed(item,identity) &&
       !fstatat(from,src,&item,AT_SYMLINK_NOFOLLOW) && confirmed(item,identity) &&
       !fstat(out,&staging) && staging.st_size==st.st_size &&
       !fstatat(to,tmp,&item,AT_SYMLINK_NOFOLLOW) && same(staging,item) && local_file(item);
    if (ok) ok=verify_copy(in,out,st,staging,journal,cancel,NULL);
#ifdef WORKSPACE_TRANSFER_FIXTURE
    if (injected("before-publish")) {
        char resume;
        puts(id);fflush(stdout);
        check(read(0,&resume,1)==1);
    }
#endif
    check(!flock(journal,LOCK_EX));
    if (!missing(journal,cancel)) { cancelled=1;ok=0; }
    if (ok) {
        recheck_parent(home,source,from);
        recheck_parent(home,path,to);
        bound_record(home,journal,"copy-intent",intent);
        bound(from,src,st);bound(to,tmp,staging);
    }
    ok=ok && exclusive(to,tmp,to,dst)==0;
    if (ok) {
        check(!fsync(to));
        interrupt_at("copy-published");
    }
    // Leave the intent recoverable when the worker failed or was cancelled.
    if (!ok) {
        copy_status(journal,id,cancelled?"Cancelled":"Failed",done,st.st_size);
        _exit(1);
    }
    copy_status(journal,id,"Copied",done,st.st_size);
    bound_record(home,journal,"copy-intent",intent);
    check(!unlinkat(journal,"copy-intent",0) && !fsync(journal));
    _exit(0);
}
static void duplicate(int home,const char *source,const char *path,int from,const char *src,int to,const char *dst,const char *op,const char *expected) {
    struct stat a,b,prior;
    check(fstatat(from,src,&prior,AT_SYMLINK_NOFOLLOW)==0 && local_file(prior));
    int in=openat(from,src,O_RDONLY|O_NOFOLLOW|O_NONBLOCK);
    // Plain copies use bounded memory. Do not increase archive limits.
    int plain=!strcmp(op,"duplicate");
    check(in>=0 && fstat(in,&a)==0 && local_file(a) && same(a,prior) && confirmed(a,expected) &&
          (plain || a.st_size<=16*1024*1024) && a.st_uid==geteuid() && !(a.st_mode&07000));
    struct stat existing;
    check(fstatat(to,dst,&existing,AT_SYMLINK_NOFOLLOW)<0 && errno==ENOENT);
#ifndef __APPLE__
    if (!path) check(mount_id(from)==mount_id(in));
#endif
    int background=plain && a.st_size>32*1024*1024;
    int journal=-1;
    if (plain) metadata_budget(in);
    if (background) {
        journal=state(home);
        check(missing(journal,"copy-intent") && worker_lock(journal));
    }
    // Tree copies already have a private .folder-* stage. Standalone
    // synchronous operations need their own durable location before writing:
    // even a killed gzip or failed fsync must leave discoverable scratch.
    int stage=to;
    char tmp[90],hidden[64],note[48];
    struct stat private_stage={0},intent={0};
    if (path && !background) {
        char id[33];random_id(id);
        snprintf(hidden,sizeof hidden,".workspace-stage-%s",id);
        snprintf(note,sizeof note,"%s.scratch",id);
        journal=state(home);
        save_record(journal,note,path,(int)strlen(path));
        check(!fstatat(journal,note,&intent,AT_SYMLINK_NOFOLLOW));
        check(!flock(journal,LOCK_UN));
        check(!mkdirat(to,hidden,0700) && !fsync(to));
        stage=child(to,hidden,0);
        private_dir(stage);
        check(!fstat(stage,&private_stage));
        strcpy(tmp,"partial");
    } else snprintf(tmp,sizeof tmp,".workspace-copy-%ld",(long)getpid());
    int out=openat(stage,tmp,O_RDWR|O_CREAT|O_EXCL|O_NOFOLLOW,0600); check(out>=0);
#ifndef __APPLE__
    if (!path) check(mount_id(to)==mount_id(out));
#endif
    if (background) {
        if (copy_worker(home,journal,source,path,in,out,a,to,tmp,from,src,dst,expected)) { puts("queued");return; }
        exit(1);
    }
    if (plain) stage_data(in,out,a,NULL);
    else check(gzip_file(in,out,!strcmp(op,"expand")) && !fsync(out));
    check(!fstat(in,&b) && confirmed(b,expected) && a.st_size==b.st_size);
    struct stat staging;
    check(!fstat(out,&staging) && !fstatat(stage,tmp,&existing,AT_SYMLINK_NOFOLLOW) &&
          same(staging,existing) && local_file(existing));
    if (plain) verify_pair(in,out,a,staging);
    if (path) {
        recheck_parent(home,source,from);
        recheck_parent(home,path,to);
        private_dir(stage);
        check(!fstatat(to,hidden,&existing,AT_SYMLINK_NOFOLLOW) && same(existing,private_stage));
        bound_record(home,journal,note,intent);
    }
#ifdef WORKSPACE_TRANSFER_FIXTURE
    if (injected("stage-collision")) {
        check(!exclusive(stage,tmp,stage,"kept"));
        int other=openat(stage,tmp,O_WRONLY|O_CREAT|O_EXCL,0600);
        check(other>=0 && write(other,"unrelated",9)==9 && !close(other));
    }
#endif
    bound(from,src,a);bound(stage,tmp,staging);
    check(!exclusive(stage,tmp,to,dst) && !fsync(to));
    if (path) {
        check(!fsync(stage) && !fstatat(to,dst,&existing,AT_SYMLINK_NOFOLLOW) && same(existing,staging) &&
              !fstatat(to,hidden,&existing,AT_SYMLINK_NOFOLLOW) && same(existing,private_stage) &&
              !unlinkat(to,hidden,AT_REMOVEDIR) && !fsync(to));
        bound_record(home,journal,note,intent);
        check(!unlinkat(journal,note,0) && !fsync(journal));
    }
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
    char text[1700];
    int len=snprintf(text,sizeof text,"%s\n\n%llu %llu%s",relative,(unsigned long long)initial.st_dev,
                     (unsigned long long)initial.st_ino,stamp);
    save_record(journal,record,text,len);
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
#ifdef WORKSPACE_TRANSFER_FIXTURE
    // Never dispatch to a real viewer in fault-injection tests.
    return;
#endif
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
// Same-volume moves need a rename-stable revision too. Keep old receipts
// readable, and refuse edited files for newly issued undo actions.
static void move_revision(struct stat st,char text[196]) {
    struct timespec m=modified(st);
#ifdef __APPLE__
    struct timespec birth=st.st_birthtimespec;
#else
    struct timespec birth={0,0};
#endif
    snprintf(text,196," file %lld:%ld:%lld:%ld:%lld:%u:%u:%u",
             (long long)birth.tv_sec,birth.tv_nsec,(long long)m.tv_sec,m.tv_nsec,
             (long long)st.st_size,(unsigned)st.st_mode,(unsigned)st.st_uid,(unsigned)st.st_gid);
}
// On a case-insensitive volume both leaves resolve before and after an
// exclusive rename. Only the actual directory entry distinguishes the two.
// Return 0 for an ordinary move, 1 for src, 2 for dst. Never guess a third
// spelling or turn a failed exclusive rename into an overwriting rename.
static int alias_position(int from,const char *src,int to,const char *dst,struct stat file) {
    struct stat other,a,b;
    if (fstatat(to,dst,&other,AT_SYMLINK_NOFOLLOW)) { check(errno==ENOENT); return 0; }
    if (!same(file,other)) return 0;
    check(strcmp(src,dst) && local_file(other) && !fstat(from,&a) && !fstat(to,&b) && same(a,b));
    check(!flock(from,LOCK_EX|LOCK_NB));
    int fd=openat(from,".",DIRFLAGS);
    check(fd>=0);
    DIR *dir=fdopendir(fd);
    check(dir);
    int position=0;
    for (;;) {
        errno=0;
        struct dirent *entry=readdir(dir);
        if (!entry) { check(!errno); break; }
        if (entry->d_ino!=file.st_ino) continue;
        check(!position);
        if (!strcmp(entry->d_name,src)) position=1;
        else if (!strcmp(entry->d_name,dst)) position=2;
        else exit(1);
    }
    check(!closedir(dir) && position);
    return position;
}
int main(int argc,char **argv) {
    umask(077);
    check(argc>1 && argc==(!strcmp(argv[1],"restore") ? 4 : 5));
#ifdef __APPLE__
    check(!setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES,IOPOL_SCOPE_PROCESS,
                          IOPOL_MATERIALIZE_DATALESS_FILES_OFF));
#endif
    const char *base=getenv("HOME");
    check(base && base[0]=='/' && base[1] && strlen(base)<4096);
    int home=open("/",DIRFLAGS);
    char path[4096],*part=path;strcpy(path,base+1);
    while (part) {
        int next=child(home,strsep(&part,"/"),0);
        close(home);home=next;
    }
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
    if (!strcmp(op,"transfercheck") || !strcmp(op,"transfer")) {
        transfer_file(home,a,b,argv[4],!strcmp(op,"transfercheck"));return 0;
    }
    if (!strcmp(op,"copycheck") || !strcmp(op,"copyrecover") || !strcmp(op,"copycancel")) {
        recover_copy(home,a,op); return 0;
    }
    if (!strcmp(op,"mkdir")) {
        int to=parent(home,b,dst);
        struct stat actual;
        check(fstat(to,&actual)==0 && confirmed(actual,argv[4]));
        check(mkdirat(to,dst,0700)==0); return 0;
    }
    if (!strcmp(op,"duplicate") || !strcmp(op,"gzip") || !strcmp(op,"expand")) {
        int from=parent(home,a,src),to=parent(home,b,dst);
        duplicate(home,a,b,from,src,to,dst,op,argv[4]);return 0;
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
        char log[1700];ssize_t n=read(fd,log,sizeof(log)-1);
        check(n>0 && n==data.st_size && !memchr(log,0,n));log[n]=0;
        char *p=log,*original=strsep(&p,"\n"),*current=strsep(&p,"\n");
        if (p && !strncmp(p,"transfer1 ",10)) {
            undo_transfer(home,journal,id,record,original,current,p,data);return 0;
        }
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
        int stamped=!strncmp(p+end," file ",6);
        check(folder || tree || stamped || !strcmp(p+end,"\n"));
        int legacy=!*current && !folder && !tree && !stamped;
        int to=resolve_parent(home,original,dst,legacy),from=journal;
        if (*current) from=parent(home,current,src);else strcpy(src,id);
        // Interrupted after intent but before rename, or after undo and
        // before receipt retirement: only retire when the original matches.
        // A different item may have taken the destination name since the
        // intent was written or the undo completed. Never move that item.
        struct stat candidate;
        int already=fstatat(from,src,&candidate,AT_SYMLINK_NOFOLLOW);
        if (already) check(errno==ENOENT);
        else already=dev!=(unsigned long long)candidate.st_dev || ino!=(unsigned long long)candidate.st_ino;
        int alias=0;
        if (!already && stamped && *current) {
            alias=alias_position(from,src,to,dst,candidate);
            already=alias==2;
        }
        int dir=already?to:from;
        const char *leaf=already?dst:src;
        struct stat actual;
        check(fstatat(dir,leaf,&actual,AT_SYMLINK_NOFOLLOW)==0 &&
              (tree || (folder ? empty_folder(dir,leaf,actual) : local_file(actual))) &&
              dev==(unsigned long long)actual.st_dev && ino==(unsigned long long)actual.st_ino);
        if (alias) {
            char snapshot[96];identity_of(candidate,snapshot);
            check(confirmed(actual,snapshot));
        }
        if (legacy) check(actual.st_uid==geteuid() && !(actual.st_mode&07000));
        if (tree) {
            char summary[64],expected[80]; inventory(dir,leaf,actual,summary);
            snprintf(expected,sizeof expected," tree %s\n",summary);
            check(!strcmp(expected,p+end));
        }
        if (stamped) {
            char rev[196];move_revision(actual,rev);
            check(!strncmp(p+end,rev,strlen(rev)) && !strcmp(p+end+strlen(rev),"\n"));
        }
        struct stat latest;
        char expected[96];identity_of(actual,expected);
        check(!fstatat(dir,leaf,&latest,AT_SYMLINK_NOFOLLOW) && confirmed(latest,expected));
        recheck_location(home,original,to,legacy);
        if (*current) recheck_parent(home,current,from);
        bound_record(home,journal,record,data);
        if (!already) check(!exclusive(from,src,to,dst));
        check(!fstatat(to,dst,&latest,AT_SYMLINK_NOFOLLOW) && same(actual,latest));
        if (alias) check(alias_position(from,src,to,dst,actual)==2);
        check(!fsync(to) && !fsync(from));
        interrupt_at("move-restored");
        bound_record(home,journal,record,data);
        check(!unlinkat(journal,record,0) && !fsync(journal));
        return 0;
    }
    int from=parent(home,a,src),to=journal;
    if(trash) strcpy(dst,id);else to=parent(home,b,dst);
    struct stat before,after;
    char summary[64],suffix[196];
    const char *expected=tree ? strsep(&argv[4],"/") : argv[4];
    check(fstatat(from,src,&before,AT_SYMLINK_NOFOLLOW)==0 && confirmed(before,expected) &&
          (tree || (folder ? empty_folder(from,src,before) : local_file(before))));
    if (tree) {
        inventory(from,src,before,summary);
        check(argv[4] && !strcmp(summary,argv[4]));
        snprintf(suffix,sizeof suffix," tree %s",summary);
    } else if (!folder) move_revision(before,suffix);
    int alias=folder || trash ? 0 : alias_position(from,src,to,dst,before);
    if (alias) check(alias==1 && !strcmp(op,"move"));
    char text[1700];
    int len=snprintf(text,sizeof text,"%s\n%s\n%llu %llu%s\n",a,trash?"":b,
                     (unsigned long long)before.st_dev,(unsigned long long)before.st_ino,
                     folder && !tree?" dir":suffix);
    save_record(journal,record,text,len);
    struct stat intent;
    check(!fstatat(journal,record,&intent,AT_SYMLINK_NOFOLLOW));
    interrupt_at("move-intent");
    if (tree) {
        inventory(from,src,before,summary);
        if (strcmp(summary,argv[4])) {
            bound_record(home,journal,record,intent);
            unlinkat(journal,record,0);return 1;
        }
    }
    recheck_parent(home,a,from);
    if (!trash) recheck_parent(home,b,to);
    bound_record(home,journal,record,intent);
    if(fstatat(from,src,&after,AT_SYMLINK_NOFOLLOW) || !same(before,after) || !confirmed(after,expected) ||
       (!tree && !(folder ? empty_folder(from,src,after) : local_file(after))) ||
       exclusive(from,src,to,dst)) {
        bound_record(home,journal,record,intent);
        unlinkat(journal,record,0);return 1;
    }
    check(fstatat(to,dst,&after,AT_SYMLINK_NOFOLLOW)==0 && same(before,after));
    check(!fsync(to) && !fsync(from));
    if (alias) check(alias_position(from,src,to,dst,before)==2);
    if (!strcmp(op,"batchmove")) puts(id);
    return 0;
}
