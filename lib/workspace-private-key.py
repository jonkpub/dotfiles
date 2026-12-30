"""Read/create an owner-private workspace service key using held descriptors.

On Darwin, reject extended allow ACLs before writing or reading credential
bytes. Output the validated key only to the caller's private stdout pipe.
"""
import os
from pathlib import Path
import re
import secrets
import stat
import sys

sys.dont_write_bytecode = True
sys.path.insert(0,str(Path(__file__).resolve().parent))
import private_files as private


def private_directory(fd):
    private.verify_dir(fd,destination=True)
    if os.fstat(fd).st_mode & 0o077:
        raise ValueError("service directory is not owner-private")


def key_data(parent,name):
    with private.regular(parent,name) as fd:
        st=os.fstat(fd)
        if stat.S_IMODE(st.st_mode)!=0o600 or st.st_size!=64:
            raise ValueError("service key is not owner-private or has wrong size")
        data=os.read(fd,65)
        private.unchanged(fd,parent,name)
        if not re.fullmatch(rb"[0-9a-f]{64}",data):
            raise ValueError("service key has invalid format")
        return data


def pair_template(template, pack):
    key=sys.stdin.buffer.read(65)
    if not re.fullmatch(rb"[0-9a-f]{64}",key):
        raise ValueError("invalid pairing input")
    parent,name=os.path.split(template)
    with private.directory(parent) as directory, private.regular(directory,name) as fd:
        st=os.fstat(fd)
        if st.st_size>64*1024**2:
            raise ValueError("oversized plugin template")
        chunks=[]; left=st.st_size
        while left:
            block=os.read(fd,min(left,1024**2))
            if not block:
                raise ValueError("template shortened")
            chunks.append(block); left-=len(block)
        if os.read(fd,1):
            raise ValueError("template grew")
        data=b"".join(chunks)
        private.unchanged(fd,directory,name)
        after=os.fstat(fd)
        if (st.st_size,st.st_mtime_ns,st.st_ctime_ns)!=(after.st_size,after.st_mtime_ns,after.st_ctime_ns):
            raise ValueError("template changed")
    marker=b"DOTFILES_LOCAL_KEY_V1".ljust(64,b"~")
    if not data.startswith(b"\0asm") or data.count(marker)!=1:
        raise ValueError("invalid plugin template")
    with private.directory(pack) as directory:
        private_directory(directory)
        # No existing file or symlink is adopted. The freshly opened
        # descriptor's ACL is checked before any key-bearing bytes are written.
        private.exclusive(directory,"plugin.wasm",data.replace(marker,key))
        os.fsync(directory)


def main():
    os.umask(0o077)
    if len(sys.argv)==4 and sys.argv[1]=="--pair":
        pair_template(*sys.argv[2:])
        return 0
    if len(sys.argv)!=3 or sys.argv[1] not in ("--read","--create","--directory"):
        return 2
    mode,path=sys.argv[1:]
    if mode=="--directory":
        with private.directory(path) as fd:
            private_directory(fd)
        return 0
    parent,name=os.path.split(path)
    if name!="key":
        raise ValueError("unexpected service key filename")
    with private.directory(parent) as fd:
        private_directory(fd)
        if mode=="--create" and not private.exists(fd,name):
            # exclusive() verifies ACL on the new descriptor before bytes.
            private.exclusive(fd,name,secrets.token_hex(32).encode("ascii"))
            os.fsync(fd)
        data=key_data(fd,name)
        if mode=="--read":
            sys.stdout.buffer.write(data)
    return 0


if __name__=="__main__":
    try:
        sys.exit(main())
    except (OSError,ValueError):
        sys.exit("Owner-private service credential check failed.")
