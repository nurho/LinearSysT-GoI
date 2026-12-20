"""The versions and programs of bench/lang: how to build each version, the
command that runs one input, and the answer it must give. Used by check.py
and run.py.

Versions
    goi-rev    the token machine (Mackie 2017) as generated C, the paper's
               network (linsyst --tpaper, with the Section 5 known-base
               optimisation, the default since December 2026) and the
               Section 5 shared question at S: cc -O2 -DSHARE_SUCC
               (bench/lang/goi/)
    goi-jump   the same with the answer->question jump: -DSHARE_SUCC -DJUMP
    goi-rev-nokb, goi-jump-nokb
               the same two from linsyst --no-known-base (bench/lang/goi-nokb/),
               the default before December 2026; not in VERSIONS, so a run
               includes them only when --versions names them
    goi-jump-opt
               goi-jump from linsyst c --opt=heights,regs,fuse
               (bench/lang/goi-opt/): the leaping machine's stacks as arrays
               with an undo log, its counters in locals, and multiplexer
               pairs fused (docs/performance.md); the same results and jump
               counts as goi-jump. Also only when --versions names it
    c          bench/lang/c/lang.c, cc -O2
    haskell    bench/lang/haskell/Lang.hs, ghc -O2 (-DHAVE_VECTOR if the
               vector package is installed)
    python     bench/lang/python/lang.py under python3 (CPython)
    pypy       the same file under pypy3
    java       bench/lang/java/Lang.java, javac; java with default options
    rust       bench/lang/rust/lang.rs, rustc -C opt-level=3

Programs (an "item" is a program with its input)
    ack M N           every version
    church K          every version, K = 16 .. 24 (two4 is church 16)
    store BYTES K     conventional versions only: the idiomatic intermediate
    stream BYTES K    conventional versions only: no intermediate
    store-vector, store-uarray BYTES K   haskell only (unboxed containers)
    empty             every version: start up and exit
"""
import os
import re
import shutil
import subprocess

HERE = os.path.dirname(os.path.abspath(__file__))
BUILD = os.path.join(HERE, "build")

VERSIONS = ["goi-rev", "goi-jump", "c", "haskell", "python", "pypy", "java", "rust"]
# the GoI versions without the known-base optimisation: only when asked for
EXTRA = ["goi-rev-nokb", "goi-jump-nokb", "goi-jump-opt"]
ALL_VERSIONS = VERSIONS + EXTRA
GOI = ("goi-rev", "goi-jump") + tuple(EXTRA)
CONVENTIONAL = [v for v in VERSIONS if v not in GOI]


def goi_base(version):
    """'goi-jump-nokb', 'goi-jump-opt' -> 'goi-jump': the machine a GoI
    version runs."""
    for suffix in ("-nokb", "-opt"):
        if version.endswith(suffix):
            return version[:-len(suffix)]
    return version
SENTINEL = "999999937"   # the input N in goi/ack2.c.in and goi/ack3.c.in
CC = os.environ.get("CC", "cc")


# Items -----------------------------------------------------------------------

def item_name(prog, args):
    return "-".join([prog] + [str(a) for a in args])


def parse_item(name):
    """'ack-2-24' -> ('ack', [2, 24])."""
    parts = name.split("-")
    if parts[0] == "store" and len(parts) > 1 and not parts[1].isdigit():
        parts = ["store-" + parts[1]] + parts[2:]
    return parts[0], [int(x) for x in parts[1:]]


def ack(m, n):
    """Closed forms of Ackermann's function for m <= 3."""
    return {0: n + 1, 1: n + 2, 2: 2 * n + 3, 3: 2 ** (n + 3) - 3}[m]


MASK = (1 << 64) - 1
MUL = 0x9E3779B97F4A7C15


def expected(prog, args):
    """The answer an item must give, or None when it is only checked by
    agreement between the versions (store and stream)."""
    if prog == "ack":
        return ack(*args)
    if prog == "church":
        return 2 ** args[0]
    if prog == "empty":
        return 0
    return None


def runs_on(version, prog):
    """Does this version have this program?"""
    if prog in ("ack", "church", "empty"):
        return True
    if prog in ("store", "stream"):
        return version in CONVENTIONAL
    if prog == "store-uarray":
        return version == "haskell"
    if prog == "store-vector":     # needs the vector package (libghc-vector-dev)
        return version == "haskell" and haskell_vector()
    return False


# Toolchains ------------------------------------------------------------------

def have(cmd):
    return shutil.which(cmd) is not None


_vector = None


def haskell_vector():
    global _vector
    if _vector is not None:
        return _vector
    try:
        out = subprocess.run(["ghc-pkg", "list", "--simple-output", "vector"],
                             capture_output=True, text=True).stdout
        _vector = "vector" in out
    except OSError:
        _vector = False
    return _vector


def available(version):
    """(True, '') or (False, reason)."""
    if version not in ALL_VERSIONS:
        return False, "unknown version (known: %s)" % ", ".join(ALL_VERSIONS)
    need = {"goi-rev": [CC], "goi-jump": [CC], "c": [CC], "haskell": ["ghc"],
            "python": ["python3"], "pypy": ["pypy3"], "java": ["javac", "java"],
            "rust": ["rustc"]}[goi_base(version)]
    missing = [c for c in need if not have(c)]
    return (not missing, "not installed: " + " ".join(missing) if missing else "")


def tool_versions():
    """One line per toolchain, for machine.txt."""
    cmds = [[CC, "--version"], ["ghc", "--version"], ["python3", "--version"],
            ["pypy3", "--version"], ["java", "-version"], ["javac", "-version"],
            ["rustc", "--version"]]
    lines = []
    for c in cmds:
        if not have(c[0]):
            lines.append("%s: not installed" % c[0])
            continue
        r = subprocess.run(c, capture_output=True, text=True)
        out = (r.stdout + r.stderr).strip().splitlines()
        lines.append("%s: %s" % (c[0], " | ".join(out[:2])))
    lines.append("haskell vector package: %s" % ("yes" if haskell_vector() else "no"))
    return lines


def sh(cmd, **kw):
    r = subprocess.run(cmd, capture_output=True, text=True, **kw)
    if r.returncode != 0:
        raise RuntimeError("build failed: %s\n%s%s" % (" ".join(cmd), r.stdout, r.stderr[-3000:]))


def compile_to(cmd, out):
    """Run a compiler command whose output is out (cmd has "-o", out) into a
    new file, then rename it over out. Overwriting a binary in place fails
    with "text file busy" on Linux while an old copy still runs, and on macOS
    the kernel may kill the new one (exit 137) for its cached code signature."""
    tmp = out + ".new"
    sh([tmp if x == out else x for x in cmd])
    os.replace(tmp, out)


def build(version):
    """Build a conventional version once (the GoI ones are built per item by
    goi_binary). Returns the build directory."""
    d = os.path.join(BUILD, version)
    os.makedirs(d, exist_ok=True)
    if version == "c":
        compile_to([CC, "-O2", "-o", os.path.join(d, "lang"), os.path.join(HERE, "c", "lang.c"), "-lpthread"],
                   os.path.join(d, "lang"))
    elif version == "haskell":
        flags = ["-DHAVE_VECTOR"] if haskell_vector() else []
        compile_to(["ghc", "-O2", "-rtsopts"] + flags + ["-outputdir", os.path.join(d, "obj"),
                    "-o", os.path.join(d, "lang"), os.path.join(HERE, "haskell", "Lang.hs")], os.path.join(d, "lang"))
    elif version == "java":
        sh(["javac", "-d", d, os.path.join(HERE, "java", "Lang.java")])
    elif version == "rust":
        compile_to(["rustc", "-C", "opt-level=3", "-o", os.path.join(d, "lang"), os.path.join(HERE, "rust", "lang.rs")],
                   os.path.join(d, "lang"))
    return d


def goi_source(prog, args, version="goi-rev"):
    """The GoI C for an item (the ack templates with the input filled in):
    from goi/, or goi-nokb/ for the -nokb versions, or goi-opt/ for
    goi-jump-opt."""
    g = os.path.join(HERE, "goi-nokb" if version.endswith("-nokb") else
                     "goi-opt" if version.endswith("-opt") else "goi")
    if prog == "ack":
        m, n = args
        if m not in (2, 3):
            raise ValueError("GoI ack is generated for m = 2 and 3 only")
        with open(os.path.join(g, "ack%d.c.in" % m)) as f:
            return f.read().replace(SENTINEL, str(n))
    if prog == "church":
        with open(os.path.join(g, "church%d.c" % args[0])) as f:
            return f.read()
    if prog == "empty":
        with open(os.path.join(g, "empty.c")) as f:
            return f.read()
    raise ValueError("no GoI version of " + prog)


def goi_flags(version, prog, args):
    """-D flags: the machine, and stack sizes big enough for the input."""
    flags = ["-DSHARE_SUCC", "-DSTEADY"]
    arrays = goi_base(version) == "goi-rev" or version.endswith("-opt")
    version = goi_base(version)
    if version == "goi-jump":
        flags.append("-DJUMP")
    if prog == "church":
        k = args[0]
        if arrays:     # the s stack of one t node holds up to 2^K counts
            flags.append("-DSMAX=((1<<%d)+4096)" % k)
        # goi-jump: each arena reserves 1 GB of address space (24 bytes a cell)
    if prog == "ack":
        # with the shared question, d (and the records) grow with the result
        big = max(1 << 17, expected(prog, args) + 4096)
        flags += ["-DDMAX=%d" % big, "-DRMAX=%d" % big]
        if arrays and version == "goi-jump":   # two undo entries per record on ack
            flags.append("-DULMAX=%d" % max(1 << 22, 2 * big))
    return flags


def goi_binary(version, prog, args, extra=()):
    """Compile the GoI C for an item (cached by its flags)."""
    d = os.path.join(BUILD, version)
    os.makedirs(d, exist_ok=True)
    flags = goi_flags(version, prog, args) + list(extra)
    tag = re.sub(r"[^A-Za-z0-9]+", "_", " ".join(extra)).strip("_")
    exe = os.path.join(d, item_name(prog, args) + ("." + tag if tag else ""))
    src = exe + ".c"
    text = goi_source(prog, args, version)
    stamp = " ".join(flags)
    if os.path.exists(exe) and os.path.exists(src + ".flags"):
        with open(src + ".flags") as f, open(src) as g:
            if f.read() == stamp and g.read() == text:
                return exe
    with open(src, "w") as f:
        f.write(text)
    compile_to([CC, "-O2"] + flags + ["-o", exe, src], exe)
    with open(src + ".flags", "w") as f:
        f.write(stamp)
    return exe


def command(version, prog, args, extra=()):
    """argv that runs one item once (STEADY in the environment repeats it).
    extra: further -D flags for GoI builds (e.g. -DMEMSTATS)."""
    a = [prog] + [str(x) for x in args]
    if version in GOI:
        return [goi_binary(version, prog, args, extra)]
    d = os.path.join(BUILD, version)
    if version == "c":
        return [os.path.join(d, "lang")] + a
    if version == "haskell":
        return [os.path.join(d, "lang")] + a
    if version == "python":
        return ["python3", os.path.join(HERE, "python", "lang.py")] + a
    if version == "pypy":
        return ["pypy3", os.path.join(HERE, "python", "lang.py")] + a
    if version == "java":
        return ["java", "-cp", d, "Lang"] + a
    if version == "rust":
        return [os.path.join(d, "lang")] + a
    raise ValueError(version)


def build_all(versions, log=print):
    """Build what can be built; return {version: reason} for the rest."""
    skipped = {}
    for v in versions:
        ok, why = available(v)
        if not ok:
            skipped[v] = why
            log("skip %s: %s" % (v, why))
            continue
        if v not in GOI and v not in ("python", "pypy"):
            try:
                build(v)
            except RuntimeError as e:
                skipped[v] = str(e).splitlines()[0]
                log("skip %s: %s" % (v, e))
    return skipped


def parse_result(stdout):
    """The answer a program printed: the number on its last line, or the
    result= field in STEADY mode."""
    m = re.search(r"\bresult=(\d+)", stdout)
    if m:
        return int(m.group(1))
    lines = stdout.strip().splitlines()
    if lines and re.fullmatch(r"\d+", lines[-1].strip()):
        return int(lines[-1].strip())
    return None
