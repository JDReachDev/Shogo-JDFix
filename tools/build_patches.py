"""Builds the byte patches for Shogo (Steam/GOG v2.2 engine) and writes patches/shogo_patches.json.

Each patch: file, file offset, original bytes, new bytes. The installer verifies the original bytes
before writing, so a different build of the game is refused instead of corrupted.
"""
import json, os, struct, sys
import pefile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from keystone import Ks, KS_ARCH_X86, KS_MODE_32

ks = Ks(KS_ARCH_X86, KS_MODE_32)
GAME = sys.argv[1]  # folder with the ORIGINAL game files (as installed by Steam/GOG)
OUT = os.path.join(os.path.dirname(__file__), "..", "files", "patches.json")


def asm(src, addr):
    enc, _ = ks.asm(src, addr)
    return bytes(enc)


def va2off(pe, va):
    return pe.get_offset_from_rva(va - pe.OPTIONAL_HEADER.ImageBase)


patches = []


def add(file, pe, raw, va, new, desc):
    off = va2off(pe, va)
    orig = raw[off:off + len(new)]
    patches.append(dict(file=file, offset=off, va=hex(va), orig=orig.hex(), new=new.hex(), desc=desc))


# ---------------------------------------------------------------------------------------------
# server.dll: ServerMgr::Update frame step.
# Retail computes delta = now - last and then clamps the step to [0.01, 0.2]. Above 100 fps every
# frame still advances game time by 0.01 s, so the whole game (AI, scripts, cutscenes, dialogue
# timing) runs faster than real time. The fix: while less than 0.01 s has passed, skip the server
# tick and keep the time accumulating, so every tick sees a real step of >= 0.01 s exactly as on
# the hardware the game was made for. Rendering is unaffected.
# ---------------------------------------------------------------------------------------------
fn = "server.dll"
p = os.path.join(GAME, fn)
pe = pefile.PE(p)
raw = open(p, "rb").read()
base = pe.OPTIONAL_HEADER.ImageBase
text = [s for s in pe.sections if s.Name.startswith(b".text")][0]
HOOK = base + 0x26A32
RESUME = base + 0x26A54
RET_OK = base + 0x26D10
CAVE = base + text.VirtualAddress + ((text.Misc_VirtualSize + 0xF) & ~0xF)
assert text.VirtualAddress + text.SizeOfRawData >= CAVE - base + 0xA0, "no room for cave"

expect = bytes.fromhex("d9450cd886f80100008bced9550cd9c0d8a618020000d99e14020000d99e18020000")
off = va2off(pe, HOOK)
assert raw[off:off + len(expect)] == expect, "server.dll: unexpected bytes at ServerMgr::Update (different game build?)"

cave_src = f"""
    fld dword ptr [ebp+0xc]
    fadd dword ptr [esi+0x1f8]
    fld st(0)
    fsub dword ptr [esi+0x218]
    push 0x3C23D70A
    fcom dword ptr [esp]
    add esp, 4
    fnstsw ax
    sahf
    jae plain
    push 0xBD4CCCCD
    fcom dword ptr [esp]
    add esp, 4
    fnstsw ax
    sahf
    jb plain
    ftst
    fnstsw ax
    sahf
    jb skip
    fstp st(0)
    fst dword ptr [ebp+0xc]
    fstp st(0)
    mov dword ptr [esi+0x214], 0x3C23D70A
    fld dword ptr [esi+0x218]
    push 0x3C23D70A
    fadd dword ptr [esp]
    add esp, 4
    fstp dword ptr [esi+0x218]
    mov ecx, esi
    jmp {RESUME:#x}
plain:
    fstp dword ptr [esi+0x214]
    fst dword ptr [ebp+0xc]
    fstp dword ptr [esi+0x218]
    mov ecx, esi
    jmp {RESUME:#x}
skip:
    fstp st(0)
    fstp st(0)
    jmp {RET_OK:#x}
"""
cave = asm(cave_src, CAVE)
assert CAVE - base + len(cave) <= text.VirtualAddress + text.SizeOfRawData, "no room for the server cave"
assert all(b == 0 for b in raw[va2off(pe, CAVE):va2off(pe, CAVE) + len(cave)])
hook = asm(f"jmp {CAVE:#x}", HOOK)
hook = hook + b"\x90" * (RESUME - HOOK - len(hook))
add(fn, pe, raw, HOOK, hook, "ServerMgr::Update: jump to real-time step accumulator")
add(fn, pe, raw, CAVE, cave, "real-time step accumulator (code cave at end of .text)")
# .text VirtualSize must cover the cave
sec_hdr_off = text.get_file_offset()
vs_off = sec_hdr_off + 8
new_vs = (CAVE - base - text.VirtualAddress) + len(cave)
new_vs = max(new_vs, text.Misc_VirtualSize)
patches.append(dict(file=fn, offset=vs_off, va=None, orig=raw[vs_off:vs_off + 4].hex(),
                    new=struct.pack("<I", new_vs).hex(), desc=".text VirtualSize covers the cave"))
assert all(b == 0 for b in raw[va2off(pe, CAVE):va2off(pe, CAVE) + len(cave)])

fn = "Client.exe"
p = os.path.join(GAME, fn)
pe = pefile.PE(p)
raw = open(p, "rb").read()
base = pe.OPTIONAL_HEADER.ImageBase
assert pe.OPTIONAL_HEADER.DllCharacteristics & 0x0040 == 0, "Client.exe is relocatable: cave address would move"

# ---------------------------------------------------------------------------------------------
# Client.exe: widescreen FOV (Hor+) with correct proportions.
# The game always keeps a 90 deg horizontal FOV and derives the vertical one linearly
# (y = x * h / w; the server even sends y = x * 3/4 whatever the screen). On 16:9 that crops the
# top and bottom (Vert-) and stretches the image vertically, since FOVs don't scale linearly.
# The fix sits where the engine copies the camera FOV into the scene description for the renderer
# (camera values untouched, so Get/SetCameraFOV round trips don't compound). From the horizontal
# FOV x the game asked for, as designed for 4:3, and the real viewport aspect A:
#     t = tan(x/2) * 3/4            (vertical half-tangent of the 4:3 view)
#     fovY = 2 atan(t), fovX = 2 atan(t * A)
# At 4:3 that gives the proper 4:3 frame; wider screens add view at the sides only.
# The code goes into a new section appended to the exe (no room left in the existing ones).
# ---------------------------------------------------------------------------------------------
F_HOOK = 0x40F4FD
F_RESUME = 0x40F517
expect = bytes.fromhex("8bb038010000 89b424d0000000 8bb03c010000 89b424d4000000".replace(" ", ""))
off = va2off(pe, F_HOOK)
assert raw[off:off + len(expect)] == expect, "Client.exe: unexpected bytes in the scene setup (different build?)"
SCR_W, SCR_H = 0x48C10C, 0x48C110
last = pe.sections[-1]
sec_va = (last.VirtualAddress + last.Misc_VirtualSize + 0xFFF) & ~0xFFF
sec_raw = (last.PointerToRawData + last.SizeOfRawData + 0x1FF) & ~0x1FF
assert sec_raw == len(raw), "Client.exe has trailing data"
assert sec_va == pe.OPTIONAL_HEADER.SizeOfImage
F_CAVE = base + sec_va
fov_src = f"""
    mov esi, dword ptr [eax+0x138]
    cmp esi, 0x40400000
    jae orig
    cmp dword ptr [eax+0x140], 0
    je userect
    cmp dword ptr [{SCR_H:#x}], 0
    jle orig
    fild dword ptr [{SCR_W:#x}]
    fild dword ptr [{SCR_H:#x}]
    jmp have
userect:
    mov esi, dword ptr [eax+0x134]
    sub esi, dword ptr [eax+0x12c]
    jle orig
    fild dword ptr [eax+0x130]
    fisub dword ptr [eax+0x128]
    fild dword ptr [eax+0x134]
    fisub dword ptr [eax+0x12c]
have:
    fdivp st(1), st(0)
    fld dword ptr [eax+0x138]
    fmul dword ptr [{F_CAVE:#x}+0x100]
    fptan
    fstp st(0)
    fmul dword ptr [{F_CAVE:#x}+0x104]
    fld st(0)
    fld1
    fpatan
    fadd st(0), st(0)
    fstp dword ptr [esp+0xd4]
    fmulp st(1), st(0)
    fld1
    fpatan
    fadd st(0), st(0)
    fstp dword ptr [esp+0xd0]
    jmp {F_RESUME:#x}
orig:
    mov esi, dword ptr [eax+0x138]
    mov dword ptr [esp+0xd0], esi
    mov esi, dword ptr [eax+0x13c]
    mov dword ptr [esp+0xd4], esi
    jmp {F_RESUME:#x}
"""
fov = asm(fov_src, F_CAVE)
assert len(fov) <= 0x100
sec = bytearray(0x400)
sec[:len(fov)] = fov
sec[0x100:0x108] = struct.pack("<ff", 0.5, 0.75)

# Input drain. Each device's DirectInput buffer holds 64 events, and the engine reads at most 64
# per frame with one GetDeviceData call. A high-polling mouse (1000 Hz and up: 2 events per report)
# fills that in a few ms, so on any slower frame the rest is dropped ("Input buffer overflow") and
# fast moves turn less than slow ones. Fix: a 1024-event buffer, and after handling a full batch
# of 64 read again until the buffer is empty.
D_HOOK, D_RESUME, D_READ = 0x42B6D9, 0x42B6DF, 0x42B479
expect = bytes.fromhex("8bb688000000")
assert raw[va2off(pe, D_HOOK):va2off(pe, D_HOOK) + 6] == expect, "Client.exe: unexpected bytes after the input loop"
# Mouse. For relative axes (DirectInput type 3) the engine didn't pass the counts on: it rebuilt a
# "rate" from the DirectInput event timestamps (~16 ms granularity), which turned smooth motion into
# a sawtooth at high FPS. Now X and Y counts (objects 0 and 1, offsets 0 and 4) go to a pending
# total, handed out at the start of each frame with a short time smoothing (tau 12 ms, from QPC;
# the tick difference is taken in integers, since D3D drops the FPU to 24-bit precision).
# A 125 Hz mouse at ~100 FPS delivers 1 or 2 reports per frame (0 then 2 when the clocks line up),
# which shows as a "slow-slow-jump" turn; the smoothing spreads the same counts evenly. Nothing is
# lost: what isn't handed out stays pending. Other relative axes (wheel) get their raw counts.
M_HOOK = 0x42B5AF
M_SKIP = 0x42B6BD      # next input event
M_RATE = 0x42B5DF      # original: rate already running
M_INIT = 0x42B5B7      # original: start a rate window
expect = bytes.fromhex("3986f4000000 7528 8b542418".replace(" ", ""))
assert raw[va2off(pe, M_HOOK):va2off(pe, M_HOOK) + len(expect)] == expect, "Client.exe: unexpected bytes in the input code (different build?)"
QPF, QPC = 0x47B12C, 0x47B130
imp = {i.name: i.address for e in pe.DIRECTORY_ENTRY_IMPORT for i in e.imports if i.name}
assert imp.get(b"QueryPerformanceFrequency") == QPF and imp.get(b"QueryPerformanceCounter") == QPC
PX, PY, LAST, FREQ, TAU, K1E4 = (F_CAVE + o for o in (0x1C0, 0x1C4, 0x1C8, 0x1D0, 0x1D8, 0x1DC))
sec[0x1D8:0x1E0] = struct.pack("<ff", 0.012, 10000.0)
mcave = asm(f"""
    cmp ebx, 3
    jne other
    mov eax, dword ptr [edi-4]
    test eax, eax
    je addx
    cmp eax, 4
    je addy
    mov eax, dword ptr [edi]
    imul eax, eax, 10000
    add dword ptr [esi+0xec], eax
    jmp {M_SKIP:#x}
addx:
    fild dword ptr [edi]
    fadd dword ptr [{PX:#x}]
    fstp dword ptr [{PX:#x}]
    jmp {M_SKIP:#x}
addy:
    fild dword ptr [edi]
    fadd dword ptr [{PY:#x}]
    fstp dword ptr [{PY:#x}]
    jmp {M_SKIP:#x}
other:
    cmp dword ptr [esi+0xf4], eax
    jne {M_RATE:#x}
    jmp {M_INIT:#x}
""", F_CAVE + 0x340)
assert len(mcave) <= 0xC0
sec[0x340:0x340 + len(mcave)] = mcave
hook = asm(f"jmp {F_CAVE + 0x340:#x}", M_HOOK)
add(fn, pe, raw, M_HOOK, hook + bytes([0x90]) * (M_INIT - M_HOOK - len(hook)), "input: relative axes (mouse) go to the raw-count cave")
D_CAVE = F_CAVE + 0x200
drain = asm(f"""
    cmp dword ptr [esp+0x1c], 0x40
    je {D_READ:#x}
    cmp dword ptr [esi+0x84], 2
    jb done
    mov eax, dword ptr [esi+0x8c]
    test eax, eax
    je done
    cmp dword ptr [eax+0xe4], 3
    jne done
    mov eax, dword ptr [esi+0x90]
    test eax, eax
    je done
    cmp dword ptr [eax+0xe4], 3
    jne done
    cmp dword ptr [{FREQ:#x}], 0
    jne have_freq
    push {FREQ:#x}
    call dword ptr [{QPF:#x}]
have_freq:
    sub esp, 8
    push esp
    call dword ptr [{QPC:#x}]
    mov eax, dword ptr [esp]
    mov edx, dword ptr [esp+4]
    mov ecx, eax
    sub ecx, dword ptr [{LAST:#x}]
    mov dword ptr [esp], ecx
    mov ecx, edx
    sbb ecx, dword ptr [{LAST + 4:#x}]
    mov dword ptr [esp+4], ecx
    mov dword ptr [{LAST:#x}], eax
    mov dword ptr [{LAST + 4:#x}], edx
    fild qword ptr [esp]
    add esp, 8
    fild qword ptr [{FREQ:#x}]
    fdivp st(1), st(0)
    fld st(0)
    fadd dword ptr [{TAU:#x}]
    fdivp st(1), st(0)
    mov eax, dword ptr [esi+0x8c]
    fld dword ptr [{PX:#x}]
    fld st(0)
    fmul st(0), st(2)
    fsub st(1), st(0)
    fxch st(1)
    fstp dword ptr [{PX:#x}]
    fmul dword ptr [{K1E4:#x}]
    fistp dword ptr [eax+0xec]
    mov eax, dword ptr [esi+0x90]
    fld dword ptr [{PY:#x}]
    fld st(0)
    fmul st(0), st(2)
    fsub st(1), st(0)
    fxch st(1)
    fstp dword ptr [{PY:#x}]
    fmul dword ptr [{K1E4:#x}]
    fistp dword ptr [eax+0xec]
    fstp st(0)
done:
    mov esi, dword ptr [esi+0x88]
    jmp {D_RESUME:#x}
""", D_CAVE)
assert len(drain) <= 0x140
sec[0x200:0x200 + len(drain)] = drain
hook = asm(f"jmp {D_CAVE:#x}", D_HOOK)
hook = hook + b"\x90" * (D_RESUME - D_HOOK - len(hook))
add(fn, pe, raw, D_HOOK, hook, "input: after a full batch of 64 events, read the device again")
B_IMM = 0x42BFBD + 4
assert raw[va2off(pe, 0x42BFBD):va2off(pe, 0x42BFBD) + 8] == bytes.fromhex("c744243840000000")
add(fn, pe, raw, B_IMM, struct.pack("<I", 1024), "input: DirectInput buffer 64 -> 1024 events")
grow = sec_raw + len(sec)
patches.append(dict(file=fn, offset=sec_raw, va=hex(F_CAVE), orig="00" * len(sec), new=bytes(sec).hex(),
                    grow=grow, desc="widescreen FOV + mouse/input code and data (new section .shogofx)"))
hook = asm(f"jmp {F_CAVE:#x}", F_HOOK)
hook = hook + b"\x90" * (F_RESUME - F_HOOK - len(hook))
add(fn, pe, raw, F_HOOK, hook, "scene setup: camera FOV goes through the widescreen fix")
# section header, section count, image size
shdr = last.get_file_offset() + 40
assert all(b == 0 for b in raw[shdr:shdr + 40]) and shdr + 40 <= pe.OPTIONAL_HEADER.SizeOfHeaders
hdr_new = struct.pack("<8sIIIIIIHHI", b".shogofx", len(sec), sec_va, len(sec), sec_raw, 0, 0, 0, 0, 0xE0000020)
patches.append(dict(file=fn, offset=shdr, va=None, orig=raw[shdr:shdr + 40].hex(), new=hdr_new.hex(),
                    desc="section header for .shogofx"))
nsec_off = pe.FILE_HEADER.get_file_offset() + 2
patches.append(dict(file=fn, offset=nsec_off, va=None, orig=raw[nsec_off:nsec_off + 2].hex(),
                    new=struct.pack("<H", pe.FILE_HEADER.NumberOfSections + 1).hex(), desc="section count +1"))
soi_off = pe.OPTIONAL_HEADER.get_file_offset() + 56
assert struct.unpack_from("<I", raw, soi_off)[0] == pe.OPTIONAL_HEADER.SizeOfImage
patches.append(dict(file=fn, offset=soi_off, va=None, orig=raw[soi_off:soi_off + 4].hex(),
                    new=struct.pack("<I", sec_va + 0x1000).hex(), desc="SizeOfImage covers .shogofx"))

# ---------------------------------------------------------------------------------------------
# AM18.dll (IMA music): it loads "dslite.dll", which modern Windows doesn't have, so music is silent.
# Point it at dsound.dll (the known community fix).
# ---------------------------------------------------------------------------------------------
fn = "AM18.dll"
p = os.path.join(GAME, fn)
raw = open(p, "rb").read()
i = raw.find(b"dslite.dll\0")
assert i > 0 and raw.count(b"dslite.dll\0") == 1
patches.append(dict(file=fn, offset=i, va=None, orig=b"dslite.dll".hex(), new=b"dsound.dll".hex(),
                    desc="music driver: dslite.dll -> dsound.dll"))

# ---------------------------------------------------------------------------------------------
# OBJECT.LTO (inside SHOGO.REZ): enemy aim.
# BaseAI::UpdateTargetPos copies the target's exact position into m_vTargetPos on every AI update
# (m_fTargetCalcDelta = 0.001 s), and the AI fires hitscan weapons straight at it: on Normal the
# enemies track you perfectly while you strafe ("aimbot"). The fix makes them aim where you were a
# moment ago: after GetObjectPos, m_vTargetPos -= target velocity * tau, with tau depending on the
# difficulty (Easy 0.3 s, Normal 0.2 s, Hard 0.1 s, Very Hard 0 = original). If you stand still they
# still hit you; if you keep moving, most shots land behind you. The code lives in the unused tail
# of .text and is position independent. Patched in place inside SHOGO.REZ: no 250 MB backup, the
# uninstaller writes the original bytes back.
# ---------------------------------------------------------------------------------------------
import aimcave
REZ = "SHOGO.REZ"
rez_pos, lto_size = aimcave.rez_find(os.path.join(GAME, REZ), "OBJECT.LTO")
with open(os.path.join(GAME, REZ), "rb") as f:
    f.seek(rez_pos); lto = f.read(lto_size)
lpe = pefile.PE(data=lto)
ltext = lpe.sections[0]
assert ltext.Name.startswith(b".text") and ltext.Misc_VirtualSize == 0x7A772 and ltext.SizeOfRawData == 0x7A800


def lto_patch(va_or_off, new, desc, is_va=True, tune=None):
    off = va2off(lpe, va_or_off) if is_va else va_or_off
    patches.append(dict(file=REZ, offset=rez_pos + off, va=hex(va_or_off) if is_va else None,
                        orig=lto[off:off + len(new)].hex(), new=new.hex(), inplace=True, desc=desc,
                        **({"tune": tune} if tune else {})))


HOOK = 0x1000EBAF   # UpdateTargetPos: call [esi+0x1d0] (GetObjectPos(m_hTarget, &m_vTargetPos))
assert lto[va2off(lpe, 0x1000EB70):va2off(lpe, 0x1000EB70) + 7] == bytes.fromhex("568b3550770d10"), "UpdateTargetPos"
assert lto[va2off(lpe, HOOK):va2off(lpe, HOOK) + 6] == bytes.fromhex("ff96d0010000")
assert lto[va2off(lpe, 0x1000FE80):va2off(lpe, 0x1000FE80) + 6] == bytes.fromhex("8b15bcb20d10"), "difficulty global"
CAVE = 0x10000000 + ltext.VirtualAddress + ((ltext.Misc_VirtualSize + 3) & ~3)
LIMIT = 0x10000000 + ltext.VirtualAddress + ltext.SizeOfRawData
SH_AIM = aimcave.PIC_PROLOGUE + """
    push dword ptr [esp+0x10]
    push dword ptr [esp+0x10]
    call dword ptr [esi+0x1d0]
    add esp, 8
    mov edi, dword ptr [esp+0x10]
    mov eax, dword ptr [esp+0x0c]
    sub esp, 12
    push esp
    push eax
    mov ecx, esi
    mov eax, dword ptr [esi]
    call dword ptr [eax+0x100]
    mov eax, dword ptr [ebx+{shell}]
    test eax, eax
    je done
    mov eax, dword ptr [eax+0x1cc8]
    cmp eax, 3
    ja done
    fld dword ptr [ebx+eax*4+{tau}]
    mov ecx, 3
lp:
    fld dword ptr [esp+ecx*4-4]
    fmul st(0), st(1)
    fsubr dword ptr [edi+ecx*4-4]
    fstp dword ptr [edi+ecx*4-4]
    loop lp
    fstp st(0)
done:
    add esp, 12
    pop edi
    pop ebx
    ret
"""
# esi = pServerDE (ServerDE vtable: +0x100 GetVelocity); [0x100db2bc] = server shell, +0x1cc8 = difficulty
cave, at = aimcave.layout(CAVE, [("aim", SH_AIM)], [("tau", struct.pack("<4f", 0.15, 0.1, 0.05, 0.0)),
                                                   ("react_t", struct.pack("<4f", 0.5, 0.4, 0.25, 0.0)),
                                                   ("window", struct.pack("<f", 1.5))], LIMIT,
                          {"shell": 0x100DB2BC})
lto_patch(HOOK, asm(f"call {CAVE:#x}", HOOK) + b"\x90", "enemy aim: target position goes through the aim fix")
# The tables are separate entries marked "tune": the installer fills them from ShogoFix_Aim.ini.
ncode = at["tau"] - CAVE
assert cave[ncode:] == struct.pack("<4f", 0.15, 0.1, 0.05, 0.0) + struct.pack("<4f", 0.5, 0.4, 0.25, 0.0) + struct.pack("<f", 1.5)
lto_patch(CAVE, cave[:ncode], "enemy aim: aim behind a moving target (code cave at end of .text)")
lto_patch(at["tau"], cave[ncode:ncode + 16], "enemy aim settings: Lag per difficulty", tune="lag")
lto_patch(at["react_t"], cave[ncode + 16:ncode + 32], "enemy aim settings: Reaction per difficulty", tune="react")
lto_patch(at["window"], cave[ncode + 32:], "enemy aim: keep-rhythm window")
lto_patch(ltext.get_file_offset() + 8, struct.pack("<I", ltext.SizeOfRawData),
          ".text VirtualSize covers the aim cave", is_va=False)

# Reaction time. BaseAI::ShootTarget starts a burst as soon as m_fCurTime > m_fFireStartTime (the end
# of the last rest), so an enemy that has not shot for a while opens fire the very moment it sees you
# round a corner. Now, when the last rest ended more than WINDOW seconds ago, the burst is postponed:
# m_fFireStartTime = now + react[difficulty] (Easy 0.5, Normal 0.4, Hard 0.25, Very Hard 0 = original)
# and ShootTarget returns as if it had started one. Enemies that keep shooting keep their rhythm.
# .text has no room left, so the code goes into the tail of .rdata (made executable); it finds its
# data from its return address, which moves together with the DLL if it is relocated.
REACT_HOOK = 0x1000BDA2   # ShootTarget, "just got done resting": mov eax,[edi+0x4c]; mov ecx,[edi+0x48]
REACT_RET_TRUE = 0x1000BDF9   # mov al,1; fstp [esi+0x3fc] (m_fFireStartTime); pop edi; pop esi; ...
def lto_bytes(va, n):
    o = va2off(lpe, va)
    return lto[o:o + n]


assert lto_bytes(0x1000BD8F, 12) == bytes.fromhex("d9863c050000d89efc030000"), "ShootTarget: fld m_fCurTime; fcomp m_fFireStartTime"
assert lto_bytes(REACT_HOOK, 6) == bytes.fromhex("8b474c8b4f48")
assert lto_bytes(REACT_RET_TRUE, 8) == bytes.fromhex("b001d99efc030000")
lrdata = lpe.sections[1]
assert lrdata.Name.startswith(b".rdata") and lrdata.Misc_VirtualSize == 0x197AA and lrdata.SizeOfRawData == 0x19800
RCAVE = 0x10000000 + lrdata.VirtualAddress + ((lrdata.Misc_VirtualSize + 1) & ~1)
RLIMIT = 0x10000000 + lrdata.VirtualAddress + lrdata.SizeOfRawData
R = REACT_HOOK + 5   # return address: edx = R at run time
SH_REACT = f"""
    mov edx, dword ptr [esp]
    fld dword ptr [esi+0x53c]
    fsub dword ptr [esi+0x3fc]
    fcomp dword ptr [edx+{(at['window'] - R) & 0xFFFFFFFF:#x}]
    fnstsw ax
    test ah, 1
    jne normal
    mov eax, dword ptr [edx+{(0x100DB2BC - R) & 0xFFFFFFFF:#x}]
    test eax, eax
    je normal
    mov eax, dword ptr [eax+0x1cc8]
    cmp eax, 3
    ja normal
    fld dword ptr [edx+eax*4+{(at['react_t'] - R) & 0xFFFFFFFF:#x}]
    fadd dword ptr [esi+0x53c]
    add dword ptr [esp], {REACT_RET_TRUE - R:#x}
    ret
normal:
    mov eax, dword ptr [edi+0x4c]
    mov ecx, dword ptr [edi+0x48]
    ret
"""
rcode = asm(SH_REACT, RCAVE)
assert RCAVE + len(rcode) <= RLIMIT, f"react code {len(rcode)} bytes, room {RLIMIT - RCAVE}"
lto_patch(REACT_HOOK, asm(f"call {RCAVE:#x}", REACT_HOOK) + b"\x90", "enemy aim: reaction time before the first burst")
lto_patch(RCAVE, rcode, "enemy aim: reaction time code (tail of .rdata)")
rh = lrdata.get_file_offset()
lto_patch(rh + 8, struct.pack("<I", lrdata.SizeOfRawData), ".rdata VirtualSize covers the reaction code", is_va=False)
lto_patch(rh + 36, struct.pack("<I", lrdata.Characteristics | 0x20000020), ".rdata executable (reaction code)", is_va=False)

os.makedirs(os.path.dirname(OUT), exist_ok=True)
json.dump(patches, open(OUT, "w"), indent=1)
for x in patches:
    print(x["file"], hex(x["offset"]), x["desc"], len(x["new"]) // 2, "bytes")
