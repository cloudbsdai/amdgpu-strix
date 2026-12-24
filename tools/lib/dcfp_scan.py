# dcfp_scan.py - read the disassembly of built objects and decide which
# floating-point or SIMD code is entered outside a kernel FPU region.
# SPDX-License-Identifier: BSD-2-Clause
#
# Part of dcfpcheck.  Pure functions plus one reader per object; the
# command line and the report are in tools/dcfpcheck.
import bisect
import re
import subprocess

OBJDUMP = "llvm-objdump"

# Region calls: DC_FP_START() and DC_FP_END() compile to these.
REGION_BEGIN = ("dc_fpu_begin", "kernel_fpu_begin")
REGION_END = ("dc_fpu_end", "kernel_fpu_end")

ARCH_X86_64 = "amd64"
ARCH_AARCH64 = "arm64"
# An x86 PC-relative relocation is the distance from its field to the address it means, measured from the field,
# so the addend is minus the bytes from the field to the end of its instruction (-4 for a branch or a lea, -8 for an
# instruction with a trailing 32-bit immediate). The target is the symbol plus the addend plus those bytes, which
# are read off the instruction itself. Only these exact types are adjusted.
X86_PCREL_TYPES = ("R_X86_64_PC32", "R_X86_64_PLT32")
FORMAT_ARCH = (("x86-64", ARCH_X86_64), ("aarch64", ARCH_AARCH64))

# what an instruction is, for the call graph
INSN_CALL = "call"
INSN_JUMP = "jump"
INSN_COND = "cond"
INSN_RET = "ret"
# what an edge of the call graph is
KIND_CALL = INSN_CALL
KIND_TAIL = "tail"
INSN_BRANCHES = (INSN_CALL, INSN_JUMP, INSN_COND)

# Status of one function that holds floating-point or SIMD code.
ST_OK = "ok"
ST_INDIRECT = "indirect"
ST_ROOT = "root"

# Operand patterns that name a floating-point or SIMD register.
_X86_REG = re.compile(r"%(?:[xyz]mm\d+|mm\d|st(?:\(\d\))?)\b")
_A64_REG = re.compile(r"(?<![\w.#])[vqdshbz](?:\d|[12]\d|3[01])(?!\w)")
# an SVE predicate register (p0.s) or an SVE predicate instruction is SIMD, whatever the other operands are
_A64_PRED = re.compile(r"(?<![\w.#])pn?(?:\d|1[0-5])\.[bhsd](?!\w)")
# a store or load of a pair of vector registers is the save or restore of state in two shapes only: a push or a pop of the stack
# pointer ([sp, #-32]! and [sp], #32), and a pair of callee-saved registers (d8 to d15, the low half of v8 to v15 that a callee keeps; never q8 to q15) at an offset
# of the stack pointer; any other pair is a copy of data (a 32-byte structure copy, also between two locals) and needs a region
# like every other vector instruction
_A64_STATE_PAIR = re.compile(r"^(?:stp|ldp)$")
_A64_SP_PUSH_POP = re.compile(r"\[sp(?:,[^\]]*\]!|\],)")
_A64_SP_BASE = re.compile(r"\[sp(?:[,\]!]|$)")
_A64_CALLEE_SAVED = re.compile(r"^d(?:[89]|1[0-5])$")
# an SVE predicate register named without a suffix (a spill or a fill: str p4, [sp]), and the first-fault register instructions
_A64_PRED_BARE = re.compile(r"(?<![\w.#])p(?:\d|1[0-5])(?![\w.])")
_A64_SVE_MNEM = re.compile(r"^(?:ptrue|pfalse|setffr|rdffr|wrffr)$")
_X86_MNEM = re.compile(r"^(?:f[a-z0-9]+|emms|ldmxcsr|stmxcsr|vzero[a-z]+)$")
# one instruction that saves or restores the floating-point state, or reads or writes its control and status words, is state handling, not
# floating-point code; one that resets or clears the state (fninit, fnclex, emms, vzeroupper, vzeroall) is floating-point code
_X86_STATE_MNEM = re.compile(r"^(?:fxsave\w*|fxrstor\w*|fnsave|frstor|fnstenv|fldenv|fnstcw|fldcw|fnstsw|stmxcsr|ldmxcsr)$")
# the disassembler's note of the symbol an address belongs to, <name+0x8>: a name is not a register
_SYMBOL_NOTE = re.compile(r"<[^>]*>")

_INSN = re.compile(r"^\s*([0-9a-f]+):(.*)$")
_LABEL = re.compile(r"^([0-9a-f]+) <(.+)>:$")
_SECT = re.compile(r"^Disassembly of section (\S+):")
_TARGET = re.compile(r"0x([0-9a-f]+)")
_ANGLE = re.compile(r"<[^>]*>")
_RELOC = re.compile(r"^([0-9a-f]+) (R_\S+)\s+(\S+)$")
_RELSEC = re.compile(r"^RELOCATION RECORDS FOR \[(\S+)\]:")
_ADDEND = re.compile(r"^(.*?)([+-]0x[0-9a-f]+)?$")


class Insn:
    __slots__ = ("addr", "mnem", "ops", "length", "fp", "kind", "target", "sym")

    def __init__(self, addr, mnem, ops, length):
        self.addr, self.mnem, self.ops, self.length = addr, mnem, ops, length
        self.fp = False
        self.kind = None      # INSN_CALL, INSN_JUMP, INSN_COND, INSN_RET or None
        self.target = None    # in-section branch target address
        self.sym = None       # callee symbol from a relocation


class Func:
    def __init__(self, obj, section, name, start):
        self.obj, self.section, self.name, self.start = obj, section, name, start
        self.insns = []
        self.edges = []        # (callee name, insn addr, min depth, kind)
        self.fp_out = 0        # FP instructions reachable outside a region
        self.fp_in = 0         # FP instructions only inside a region
        self.addr_taken = False
        self.addrs = None


class Obj:
    def __init__(self, path, arch):
        self.path, self.arch = path, arch
        self.name = path.rsplit("/", 1)[-1]
        self.funcs = []

    @property
    def has_fp(self):
        return any(f.fp_out or f.fp_in for f in self.funcs)


def run_objdump(args):
    try:
        p = subprocess.run([OBJDUMP] + args, capture_output=True, text=True, check=False)
    except FileNotFoundError:
        raise OSError("%s not found; install the llvm package" % OBJDUMP) from None
    if p.returncode != 0:
        raise OSError("%s %s: %s" % (OBJDUMP, " ".join(args), p.stderr.strip() or "failed"))
    return p.stdout


def object_arch(text):
    first = text.split("\n", 3)[:3]
    for line in first:
        if "file format" in line:
            fmt = line.rsplit("file format", 1)[1].lower()   # from the right: the path in front of it may hold the words
            for key, arch in FORMAT_ARCH:
                if key in fmt:
                    return arch
    raise ValueError("not a x86-64 or aarch64 ELF object")


def is_fp(arch, mnem, ops):
    ops = _SYMBOL_NOTE.sub("", ops)
    if arch == ARCH_X86_64:
        return bool((_X86_MNEM.match(mnem) and not _X86_STATE_MNEM.match(mnem)) or _X86_REG.search(ops))
    if _A64_PRED.search(ops) or _A64_PRED_BARE.search(ops) or _A64_SVE_MNEM.match(mnem):
        return True
    if _A64_STATE_PAIR.match(mnem) and _A64_REG.search(ops) and _A64_SP_BASE.search(ops):
        regs = _A64_REG.findall(ops)
        if _A64_SP_PUSH_POP.search(ops) or all(_A64_CALLEE_SAVED.match(r) for r in regs):
            return False
    return bool(_A64_REG.search(ops))


_X86_RET = ("ret", "retq", "iretq", "ud2", "hlt")
_A64_COND = ("cbz", "cbnz", "tbz", "tbnz")
_A64_RET = ("eret", "brk", "udf")


def _classify_x86(m):
    if m.startswith("call"):
        return INSN_CALL
    if m.startswith("jmp"):
        return INSN_JUMP
    if m.startswith(("j", "loop")):
        return INSN_COND
    return INSN_RET if m in _X86_RET else None


def _classify_a64(m):
    if m == "bl" or m.startswith("blr"):
        return INSN_CALL
    if m == "b" or (m.startswith("br") and m != "brk"):
        return INSN_JUMP
    if m.startswith("b.") or m in _A64_COND:
        return INSN_COND
    return INSN_RET if m.startswith("ret") or m in _A64_RET else None


def classify(arch, mnem, ops):
    """Return (kind, target address or None) for a branch instruction."""
    m = mnem.lower()
    kind = _classify_x86(m) if arch == ARCH_X86_64 else _classify_a64(m)
    found = _TARGET.findall(_ANGLE.sub("", ops))
    if kind in (INSN_RET, None) or not found or "*" in ops or m.startswith("br"):
        return kind, None
    return kind, int(found[-1], 16)


def _strip_comment(arch, text):
    """Drop the trailing comment; '#' starts one on x86 but marks an immediate on arm64."""
    return text.split("#" if arch == ARCH_X86_64 else "//")[0].strip()


def _raw_length(raw):
    """Bytes of an instruction from its raw-bytes column: two hex digits a byte, in groups of one byte (x86) or four (arm64)."""
    return sum(len(tok) // 2 for tok in raw.split())


def _add_insn(arch, path, func, line, m):
    """Add the instruction on a disassembly line (address, raw bytes, a tab, mnemonic and operands) to func."""
    raw, _tab, rest = m.group(2).partition("\t")
    words = rest.split(None, 1)
    if not words:
        return
    length = _raw_length(raw)
    if length == 0:
        raise ValueError("%s: no raw bytes in the disassembly at %s" % (path, line.strip()))
    ops = _strip_comment(arch, words[1]) if len(words) > 1 else ""
    ins = Insn(int(m.group(1), 16), words[0], ops, length)
    ins.fp = is_fp(arch, ins.mnem, ins.ops)
    ins.kind, ins.target = classify(arch, ins.mnem, ins.ops)
    func.insns.append(ins)


def parse_disassembly(path, text):
    arch = object_arch(text)
    obj = Obj(path, arch)
    cur, section = None, None
    for line in text.split("\n"):
        m = _SECT.match(line)
        if m:
            section, cur = m.group(1), None
            continue
        m = _LABEL.match(line)
        if m and section:
            cur = Func(obj, section, m.group(2), int(m.group(1), 16))
            obj.funcs.append(cur)
            continue
        m = _INSN.match(line)
        if m and cur is not None:
            _add_insn(arch, path, cur, line, m)
    return obj


def parse_relocs(text):
    """Return {section: [(offset, type, symbol, addend)]}."""
    out, sec = {}, None
    for line in text.split("\n"):
        m = _RELSEC.match(line)
        if m:
            sec = m.group(1)
            out[sec] = []
            continue
        m = _RELOC.match(line)
        if m and sec:
            sym, add = _ADDEND.match(m.group(3)).groups()
            out[sec].append((int(m.group(1), 16), m.group(2), sym, int(add, 16) if add else 0))
    return out


def _extent(f):
    """Bytes from the function's start to the end of its last instruction, as disassembled."""
    if not f.insns:
        return 1
    return f.insns[-1].addr - f.start + f.insns[-1].length


def _build_lookup(obj):
    obj.lookup = {}
    for f in obj.funcs:
        obj.lookup.setdefault(f.section, []).append(f)
    for sec, fl in obj.lookup.items():
        fl.sort(key=lambda f: f.start)
        obj.lookup[sec] = ([f.start for f in fl], fl)


def _func_at(obj, section, off):
    ent = obj.lookup.get(section)
    if not ent:
        return None
    n = bisect.bisect_right(ent[0], off) - 1
    if n < 0:
        return None
    f = ent[1][n]
    return f if off < f.start + _extent(f) else None


def _insn_at(f, off):
    if f.addrs is None:
        f.addrs = [i.addr for i in f.insns]
    addrs = f.addrs
    n = bisect.bisect_right(addrs, off) - 1
    return f.insns[n] if n >= 0 else None


def attach_relocs(obj, relocs):
    """Bind text relocations to the instruction that holds them; note code
    whose address is taken, in text (a lea or adrp) or in data."""
    _build_lookup(obj)
    for sec, rels in relocs.items():
        for off, rtype, sym, add in rels:
            holder = _func_at(obj, sec, off)
            ins = _insn_at(holder, off) if holder else None
            adj = _field_to_end(holder, ins, off) if rtype in X86_PCREL_TYPES and obj.arch == ARCH_X86_64 else 0
            if ins is not None and ins.kind in INSN_BRANCHES:
                ins.sym = _resolve(obj, sym, add, adj)
            else:
                _mark_taken(obj, sym, add, adj)


def _field_to_end(holder, ins, off):
    """Bytes from a relocation field to the end of its instruction; 0 when the field is not inside an instruction
    (a relative data entry points at its target exactly)."""
    if holder is None or ins is None:
        return 0
    end = ins.addr + ins.length
    return end - off if off < end else 0


def _resolve(obj, sym, add, adj):
    if sym.startswith("."):
        f = _func_at(obj, sym, add + adj)
        return f.name if f else None
    return sym


def _mark_taken(obj, sym, add, adj):
    name = _resolve(obj, sym, add, adj)
    if name:
        for f in obj.by_name.get(name, ()):
            f.addr_taken = True


def region_delta(name):
    if name in REGION_BEGIN:
        return 1
    if name in REGION_END:
        return -1
    return 0


def _successors(ins, n, index):
    i = ins[n]
    succ = []
    if i.kind not in (INSN_JUMP, INSN_RET) and n + 1 < len(ins):
        succ.append(n + 1)
    if i.kind in (INSN_JUMP, INSN_COND) and i.sym is None and i.target in index:
        succ.append(index[i.target])
    return succ


def _initial_state(ins, start):
    """The depth list and the worklist a depth pass begins with."""
    if start:
        return list(start), list(range(len(ins)))
    depth = [None] * len(ins)
    if not ins:
        return depth, []
    depth[0] = 0
    return depth, [0]


def _out_depth(i, d_in):
    if i.kind in (INSN_CALL, INSN_JUMP) and i.sym:
        return max(0, d_in + region_delta(i.sym))
    return d_in


def _region_depths(f, start=None):
    """Minimum region depth on entry to every instruction (None: unreachable)."""
    ins = f.insns
    index = {i.addr: n for n, i in enumerate(ins)}
    depth, work = _initial_state(ins, start)
    while work:
        n = work.pop()
        d_out = _out_depth(ins[n], depth[n])
        for s in _successors(ins, n, index):
            if depth[s] is None or d_out < depth[s]:
                depth[s] = d_out
                work.append(s)
    return depth


def _seed_indirect(f, depth):
    """Code only an indirect jump (a switch table) reaches has no direct
    predecessor; give it the smallest depth of an indirect jump, then
    follow it like any other code."""
    jumps = [depth[n] for n, i in enumerate(f.insns)
             if i.kind == INSN_JUMP and i.target is None and i.sym is None and depth[n] is not None]
    if not jumps or None not in depth:
        return depth
    floor = min(jumps)
    return _region_depths(f, [floor if d is None else d for d in depth])


def _callee_of(f, i, inside):
    """Name of the function a call or branch leaves to, or None."""
    if i.kind not in INSN_BRANCHES:
        return None
    if i.sym:
        return i.sym
    if i.target is None or i.target in inside:
        return None
    name = _name_at(f, i.target)
    return name if i.kind == INSN_CALL or name != f.name else None


def analyse_function(f):
    """Fill the call edges and the floating-point counts of one function."""
    depth = _seed_indirect(f, _region_depths(f))
    inside = {i.addr for i in f.insns}
    for n, i in enumerate(f.insns):
        d = depth[n]
        if d is None:
            continue
        if i.fp:
            if d == 0:
                f.fp_out += 1
            else:
                f.fp_in += 1
        callee = _callee_of(f, i, inside)
        if callee and region_delta(callee) == 0:
            f.edges.append((callee, i.addr, d, KIND_CALL if i.kind == INSN_CALL else KIND_TAIL))


def _name_at(f, addr):
    g = _func_at(f.obj, f.section, addr)
    return g.name if g else None


def index_names(obj):
    """The functions of an object by name (a name can repeat across sections)."""
    obj.by_name = {}
    for f in obj.funcs:
        obj.by_name.setdefault(f.name, []).append(f)


def objdump_path(path):
    """A relative path that starts with a dash is not an option for objdump."""
    return "./" + path if path.startswith("-") else path


def read_object(path):
    path = objdump_path(path)
    text = run_objdump(["-d", path])
    obj = parse_disassembly(path, text)
    index_names(obj)
    attach_relocs(obj, parse_relocs(run_objdump(["-r", path])))
    for f in obj.funcs:
        analyse_function(f)
    return obj
