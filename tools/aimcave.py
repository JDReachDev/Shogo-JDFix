"""Shared helpers for the enemy-aim fix: REZ reader + cave layout."""
import struct
from keystone import Ks, KS_ARCH_X86, KS_MODE_32

ks = Ks(KS_ARCH_X86, KS_MODE_32)


def asm(src, addr):
    enc, _ = ks.asm(src, addr)
    return bytes(enc)


def rez_find(path, want):
    """(pos, size) of a file inside a LithTech 1.0 .REZ archive, e.g. 'OBJECT.LTO'."""
    def cstr(b, o):
        e = b.index(b"\0", o)
        return b[o:e].decode("latin-1"), e + 1

    def walk(f, pos, size, prefix):
        f.seek(pos); b = f.read(size); o = 0
        while o < size:
            typ, p, sz, _ = struct.unpack_from("<IIII", b, o); o += 16
            if typ == 1:
                name, o = cstr(b, o)
                r = walk(f, p, sz, prefix + name + "\\")
                if r: return r
            else:
                _, ext, nkeys = struct.unpack_from("<I4sI", b, o); o += 12 + 4 * nkeys
                name, o = cstr(b, o)
                _, o = cstr(b, o)
                full = prefix + name + "." + ext.rstrip(b"\0").decode("latin-1")[::-1]
                if full.lower() == want.lower(): return p, sz
        return None

    with open(path, "rb") as f:
        _, rpos, rsize = struct.unpack_from("<III", f.read(0xA8), 0x7F)
        return walk(f, rpos, rsize, "")


# Every cave routine starts with  push ebx / push edi / call $+5 / pop ebx,  so ebx holds the run-time
# address of 'base' = routine start + 7. Data and globals are then addressed as [ebx + (target - base)]:
# the code keeps working if the game loads OBJECT.LTO at another address (the DLL has relocations,
# the cave has none).
PIC_PROLOGUE = "push ebx\npush edi\ncall {next}\npop ebx\n"
PIC_BASE_OFF = 7


def layout(start, routines, data, limit, globs=None):
    """routines: list of (name, template); a template may use {X} for any routine, data or global
    name X (replaced by X - base, a displacement from ebx) and {abs_X} (absolute address, for calls).
    data: list of (name, bytes). Iterates until the encodings stop changing size."""
    globs = dict(globs or {})
    names = [n for n, _ in routines] + [n for n, _ in data]
    addrs = {k: start + 0x40000 for k in names}
    addrs.update(globs)
    for _ in range(10):
        new, a, blobs = dict(globs), start, []
        for n, t in routines:
            new[n] = a
            code = asm(_fill(t, a, addrs), a)
            blobs.append(code + b"\x90" * ((-len(code)) & 3))
            a += len(blobs[-1])
        for n, b in data:
            new[n] = a
            blobs.append(b)
            a += len(b)
        if new == addrs:
            break
        addrs = new
    else:
        raise RuntimeError("cave layout does not converge")
    assert a <= limit, f"cave too large: {a - start} bytes, room {limit - start}"
    return b"".join(blobs), addrs


def _fill(t, at, addrs):
    base = at + PIC_BASE_OFF
    vals = {"next": hex(base)}
    for k, v in addrs.items():
        vals[k] = hex((v - base) & 0xFFFFFFFF)
        vals["abs_" + k] = hex(v)
    return t.format(**vals)
