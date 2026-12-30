/* Darwin-only SQLite boundary. Re-executed through the same Blood binary,
 * whose startup guard must succeed before routing here. No PATH executable,
 * shell metacommands, extension loading or arbitrary database destination. */
#ifdef __APPLE__
#ifndef _DARWIN_C_SOURCE
#define _DARWIN_C_SOURCE 1
#endif
#include <libproc.h>
#include <sys/resource.h>
#include <sys/acl.h>
#include <sys/stat.h>
#include <sys/mount.h>
#include <sys/types.h>
#include <fcntl.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <errno.h>
#include <sqlite3.h>
#include "traversal_guard.h"

/* Same Darwin ACL policy as lib/private_files.py: allow deny-only ACLs
 * (including the standard home-directory deny-delete entry), reject allows
 * and unknown/unreadable ACLs. Mode bits alone omit extended grants. */
static int deny_only_acl(int fd) {
    errno=0;
    acl_t acl=acl_get_fd_np(fd,ACL_TYPE_EXTENDED);
    if(!acl) return errno==ENOENT;
    int ok=acl_valid(acl)==0;
    int index=ACL_FIRST_ENTRY;
    while(ok) {
        acl_entry_t entry;
        errno=0;
        if(acl_get_entry(acl,index,&entry)!=0) { ok=errno==EINVAL; break; }
        acl_tag_t tag;
        if(acl_get_tag_type(entry,&tag)!=0 || tag!=ACL_EXTENDED_DENY) {ok=0;break;}
        index=ACL_NEXT_ENTRY;
    }
    acl_free(acl);
    return ok;
}
static int local_resident(int fd, const struct stat *st) {
    struct statfs fs;
    return !(st->st_flags & SF_DATALESS) && !fstatfs(fd,&fs) && (fs.f_flags & MNT_LOCAL);
}
static int trusted_directory(int fd,int user_owned,int final_private) {
    struct stat st;
    return fd>=0 && !fstat(fd,&st) && S_ISDIR(st.st_mode) && local_resident(fd,&st) &&
        deny_only_acl(fd) && (st.st_uid==geteuid() || (!user_owned && st.st_uid==0)) &&
        (!(st.st_mode&0022) || (!user_owned && (st.st_mode&S_ISVTX))) &&
        (!final_private || !(st.st_mode&0077));
}
static int same_identity(const struct stat *a,const struct stat *b) {
    return a->st_dev==b->st_dev && a->st_ino==b->st_ino;
}
static int valid_leaf(const struct stat *st,int executable,dev_t device) {
    return S_ISREG(st->st_mode) && st->st_dev==device && !(st->st_flags&SF_DATALESS) &&
        !(st->st_mode&0022) && (st->st_uid==geteuid() || (executable && st->st_uid==0)) &&
        (executable ? (st->st_mode&0111)!=0 : st->st_nlink==1);
}
static int check_path_leaf(int fd,const char *name,int required,dev_t device,int executable) {
    struct stat before,opened,after;
    if(fstatat(fd,name,&before,AT_SYMLINK_NOFOLLOW)) return !required && errno==ENOENT;
    if(!valid_leaf(&before,executable,device)) return 0;
    int leaf=openat(fd,name,O_RDONLY|O_NONBLOCK|O_NOFOLLOW|O_CLOEXEC);
    if(leaf<0) return 0;
    int ok=!fstat(leaf,&opened) && valid_leaf(&opened,executable,device) &&
        same_identity(&before,&opened) && local_resident(leaf,&opened) && deny_only_acl(leaf) &&
        !fstatat(fd,name,&after,AT_SYMLINK_NOFOLLOW) && valid_leaf(&after,executable,device) &&
        same_identity(&opened,&after);
    close(leaf);
    return ok;
}
static int verify_executable(const char *path) {
    char copy[PATH_MAX];
    if(!path || path[0]!='/' || !path[1] || strlen(path)>=sizeof copy) return 0;
    strcpy(copy,path);
    int fd=open("/",O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
    if(fd<0) return 0;
    int ok=trusted_directory(fd,0,0);
    char *part=copy+1;
    while(ok) {
        char *next=strchr(part,'/'); if(next) *next++=0;
        if(!part[0] || !strcmp(part,".") || !strcmp(part,"..")) {ok=0;break;}
        if(!next) {
            struct stat dir;
            ok=!fstat(fd,&dir) && check_path_leaf(fd,part,1,dir.st_dev,1);
            break;
        }
        int child=openat(fd,part,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
        close(fd);fd=child;
        ok=trusted_directory(fd,0,0);
        part=next;
    }
    if(fd>=0) close(fd);
    return ok;
}
/* Clear any inherited caller value for every invocation. Only SQLite-using
 * routes request executable verification. A sandbox may prohibit inspection
 * of the executable ancestors without making a non-SQL operation unsafe. */
int workspace_sqlite_init(int prepare) {
    if(unsetenv("WORKSTATION_SQL_SELF")) return -1;
    if(!prepare) return 0;
    if(prepare!=1) return -1;
    char path[PROC_PIDPATHINFO_MAXSIZE]={0}, resolved[PATH_MAX];
    if(!workspace_traversal_readback_impl() || proc_pidpath(getpid(),path,sizeof path)<=0 ||
        !memchr(path,0,sizeof path) || !realpath(path,resolved) || !verify_executable(resolved)) return 0;
    /* Never accept a caller's value. Derive the path from the running process
     * and inspect its current descriptor/name plus trusted ancestors. This
     * does not pin the loaded text inode against same-user replacement. */
    return setenv("WORKSTATION_SQL_SELF",resolved,1) ? -1 : 1;
}
static int check_state(const char *path,int write) {
    const char *home=getenv("HOME");
    char dir[PATH_MAX], expected[PATH_MAX], leaf[32];
    if (!home || home[0]!='/' || !home[1] || home[strlen(home)-1]=='/' ||
        strlen(home)>=sizeof dir-64 || strstr(home,"//")) return 0;
    if (snprintf(dir,sizeof dir,"%s/.local/share/dev-stack",home)<0) return 0;
    const char *names[]={"monitor.db","search.db"};
    int match=0;
    for (unsigned i=0;i<2;i++) {
        if (snprintf(expected,sizeof expected,"%s/%s",dir,names[i])<0) return 0;
        if (!strcmp(path,expected)) { strcpy(leaf,names[i]); match=1; break; }
    }
    if (!match) return 0;
    int fd=open("/",O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
    if(fd<0) return 0;
    char *part=dir+1; size_t walked=0, hlen=strlen(home);
    int ok=trusted_directory(fd,0,0);
    while (part && ok) {
        char *next=strchr(part,'/'); if(next) *next++=0;
        if (!part[0] || !strcmp(part,".") || !strcmp(part,"..")) { ok=0; break; }
        walked+=strlen(part)+1;
        int child=openat(fd,part,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
        close(fd);fd=child;
        if(!trusted_directory(fd,walked>=hlen,!next)) {ok=0;break;}
        part=next;
    }
    if(ok) {
        struct stat parent;
        ok=!fstat(fd,&parent) && check_path_leaf(fd,leaf,!write,parent.st_dev,0);
        const char *suffixes[]={"-wal","-shm","-journal"};
        for(unsigned i=0;i<3 && ok;i++) {
            char side[64]; snprintf(side,sizeof side,"%s%s",leaf,suffixes[i]);
            ok=check_path_leaf(fd,side,0,parent.st_dev,0);
        }
    }
    if(fd>=0) close(fd);
    return ok;
}

/* Match sqlite CLI's default list output used by the Blood protocol: a pipe
 * between values, NULL as empty text, newline between rows, no headers. */
static int row(void *unused,int count,char **values,char **names) {
    (void)unused;(void)names;
    for(int i=0;i<count;i++) {
        if(i && putchar('|')==EOF) return 1;
        if(values[i] && fputs(values[i],stdout)==EOF) return 1;
    }
    return putchar('\n')==EOF;
}
static int restrict_sql(void *unused,int action,const char *one,const char *two,
                        const char *db,const char *trigger) {
    (void)unused;(void)two;(void)db;(void)trigger;
    /* VACUUM uses an empty internal temporary attach. Do not permit SQL to
     * open another database path or set external data/temp directory paths. */
    if(action==SQLITE_ATTACH && one && one[0]) return SQLITE_DENY;
    if(action==SQLITE_PRAGMA && one && (!sqlite3_stricmp(one,"temp_store_directory") ||
                                      !sqlite3_stricmp(one,"data_store_directory"))) return SQLITE_DENY;
    return SQLITE_OK;
}
static int fts5_supported(void) {
    sqlite3 *probe=NULL;
    int rc=sqlite3_open_v2(":memory:",&probe,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE,NULL);
    if(rc==SQLITE_OK) rc=sqlite3_exec(probe,"CREATE VIRTUAL TABLE probe USING fts5(body);",NULL,NULL,NULL);
    if(probe && sqlite3_close(probe)!=SQLITE_OK) rc=SQLITE_ERROR;
    return rc==SQLITE_OK;
}
static char *query_input(void) {
    size_t n=0,cap=8192;
    char *buf=malloc(cap); if(!buf) return NULL;
    while(!feof(stdin)) {
        if(n==cap-1) {
            if(cap>=64u*1024u*1024u) {free(buf);return NULL;}
            cap*=2; char *larger=realloc(buf,cap); if(!larger){free(buf);return NULL;} buf=larger;
        }
        size_t got=fread(buf+n,1,cap-n-1,stdin);
        if(ferror(stdin)||memchr(buf+n,0,got)){free(buf);return NULL;}n+=got;
    }
    buf[n]=0;return buf;
}

int workspace_sqlite_execute(const unsigned char *bytes,size_t n,int write) {
#ifndef SQLITE_OPEN_NOFOLLOW
    (void)bytes;(void)n;(void)write;return 1;
#else
    char path[PATH_MAX];sqlite3 *db=NULL;
    if(!workspace_traversal_readback_impl() || !bytes || !n || n>=sizeof path ||
        memchr(bytes,0,n) || (write!=0 && write!=1)) return 1;
    memcpy(path,bytes,n);path[n]=0;
    if(!check_state(path,write) || !fts5_supported()) return 1;
    char *query=query_input(); if(!query) return 1;
    umask(077); /* This is the dedicated SQL child, not the long-lived server. */
    int mode=write ? SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE : SQLITE_OPEN_READONLY;
    int rc=sqlite3_open_v2(path,&db,mode|SQLITE_OPEN_NOFOLLOW,NULL);
    if(rc==SQLITE_OK && check_state(path,write) && sqlite3_busy_timeout(db,5000)==SQLITE_OK &&
       sqlite3_set_authorizer(db,restrict_sql,NULL)==SQLITE_OK) {
        /* Extension loading is disabled by SQLite default; never enable it. */
        rc=sqlite3_exec(db,query,row,NULL,NULL);
    } else rc=SQLITE_ERROR;
    free(query);
    if(db && sqlite3_close(db)!=SQLITE_OK) rc=SQLITE_ERROR;
    return rc!=SQLITE_OK || fflush(stdout)==EOF || ferror(stdout);
#endif
}
#else
#include <stddef.h>
int workspace_sqlite_init(int prepare) { (void)prepare;return 0; }
int workspace_sqlite_execute(const unsigned char *bytes,size_t n,int write) {
    (void)bytes;(void)n;(void)write;return 1; /* Linux keeps its existing CLI. */
}
#endif
