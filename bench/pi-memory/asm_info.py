#!/usr/bin/env python3
"""Read what we need from AArch64 assembly (gcc -S or clang -S; GNU or Apple
syntax).

    python3 asm_info.py ack  ackstack.s  OUT.json   # frame size, recursion
    python3 asm_info.py madd memtest.s   OUT.json   # f is really computed

ack: for every function whose name is ack or starts with "ack." (gcc clones
such as ack.part.0), report
  frame_bytes   bytes the prologue reserves: a pre-indexed store
                "stp ..., [sp, #-N]!" plus any "sub sp, sp, #N" before the
                first call or branch out
  saved_regs    registers the prologue stores (each 8 bytes written)
  calls         "bl ack*" sites: calls that stay recursive (each one nests)
  tail_branches "b ack*" sites: tail calls compiled as a branch (the frame
                is popped, then pushed again by the prologue)
  loops         backward branches inside the function (tail calls the
                compiler turned into a loop show up as these)
  early_exit    a ret or a branch past the prologue before it runs (clang
                returns ack(0, n) without writing a frame)
madd: for store_pass and recompute_pass, whether the function body contains
a multiply (madd/mul/umulh) inside a loop. Exit status 1 if either does not.
"""
import json
import re
import sys

LABEL = re.compile(r"^([A-Za-z_.$][\w.$]*):")
LOCAL = re.compile(r"^(\.L|L[A-Z]|Ltmp|Lloh|lCPI|ltmp)")


def functions(text):
    """{name: [instruction lines]}; Apple names lose their leading _."""
    funcs, cur, labels = {}, None, {}
    for raw in text.splitlines():
        line = raw.split("//")[0].split(";")[0].rstrip()
        m = LABEL.match(line)
        if m:
            name = m.group(1)
            if LOCAL.match(name):
                if cur is not None:
                    labels[cur][name] = len(funcs[cur])
                continue
            cur = name[1:] if name.startswith("_") else name
            funcs[cur], labels[cur] = [], {}
            continue
        if cur is None:
            continue
        s = line.strip()
        if not s or s.startswith("."):
            if s.startswith(".size") or s.startswith(".cfi_endproc"):
                pass
            continue
        funcs[cur].append(s)
    return funcs, labels


COND = {"eq", "ne", "cs", "hs", "cc", "lo", "mi", "pl", "vs", "vc",
        "hi", "ls", "ge", "lt", "gt", "le", "al"}


def is_branch(op):
    """Local branches: b, cbz/cbnz, tbz/tbnz, and conditional branches in
    both spellings, b.ne (clang) and bne (gcc)."""
    return (op in ("b", "cbz", "cbnz", "tbz", "tbnz") or op.startswith("b.")
            or (op[:1] == "b" and op[1:] in COND))


def target(ins):
    parts = ins.replace(",", " ").split()
    return parts[-1] if parts else ""


def norm(name):
    return name[1:] if name.startswith("_") else name


def imm(s):
    s = s.strip().lstrip("#")
    return int(s, 16) if s.lower().startswith(("0x", "-0x")) else int(s)


def ack_info(text):
    funcs, labels = functions(text)
    out = {}
    for name, body in funcs.items():
        if not (name == "ack" or name.startswith("ack.")):
            continue
        frame, saved, early, stored = 0, 0, False, False
        for ins in body[:40]:          # the prologue: up to the first call
            op = ins.split()[0]
            if op == "bl":
                break
            pre = re.search(r"\[sp,\s*#?(-?(?:0x)?[0-9a-fA-F]+)\]!", ins)
            sub = re.match(r"sub\s+sp,\s*sp,\s*#?((?:0x)?[0-9a-fA-F]+)", ins)
            if sub:
                frame += imm(sub.group(1))
            elif op in ("stp", "str") and re.search(r"\[sp\b", ins):
                if pre:
                    frame += -imm(pre.group(1))
                saved += 2 if op == "stp" else 1
                stored = True
            elif not stored and (op in ("ret", "cbz", "cbnz", "tbz", "tbnz", "b") or op.startswith("b.")):
                early = True
        calls = [i for i in body if i.split()[0] == "bl" and norm(target(i)).split("@")[0].startswith("ack")]
        tails = [i for i in body if i.split()[0] == "b" and norm(target(i)).startswith("ack")]
        loops = 0
        for idx, ins in enumerate(body):
            op = ins.split()[0]
            if is_branch(op):
                t = target(ins)
                if t in labels[name] and labels[name][t] <= idx:
                    loops += 1
        out[name] = {"frame_bytes": frame, "saved_regs": saved, "calls": len(calls),
                     "tail_branches": len(tails), "loops": loops, "early_exit": early,
                     "instructions": len(body)}
    return out


def madd_info(text):
    funcs, labels = functions(text)
    out = {}
    for name in ("store_pass", "recompute_pass"):
        body = funcs.get(name, [])
        mul_at = [i for i, ins in enumerate(body) if ins.split()[0] in ("madd", "mul", "umulh", "msub")]
        back = [i for i, ins in enumerate(body)
                if is_branch(ins.split()[0])
                and target(ins) in labels.get(name, {}) and labels[name][target(ins)] <= i]
        in_loop = any(labels[name][target(body[b])] <= m <= b for b in back for m in mul_at)
        out[name] = {"found": bool(body), "multiplies": len(mul_at), "multiply_in_loop": in_loop}
    return out


def main():
    if len(sys.argv) != 4 or sys.argv[1] not in ("ack", "madd"):
        sys.exit(__doc__)
    text = open(sys.argv[2]).read()
    info = ack_info(text) if sys.argv[1] == "ack" else madd_info(text)
    json.dump(info, open(sys.argv[3], "w"), indent=2)
    print(json.dumps(info))
    if sys.argv[1] == "madd" and not all(v["multiply_in_loop"] for v in info.values()):
        print("ERROR: f's multiply-add is missing from a pass: the compiler may have folded it", file=sys.stderr)
        sys.exit(1)
    if sys.argv[1] == "ack" and not info:
        print("ERROR: no ack function found in the assembly (inlined?)", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
