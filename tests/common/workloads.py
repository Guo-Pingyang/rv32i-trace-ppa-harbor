"""Design-independent program bank. Each tag fixes ROM layout, registers, data and bus timing."""
from random import Random
from isa import assemble_body
from sim import cases as public_cases

# Development and holdout seeds were assigned before running candidate implementations.
SPLITS = {
    "diamond_dev": ("diamond", 104729, 7, 0, 3, False),
    "pointer_dev": ("pointer", 104759, 6, 1, 5, False),
    "stream_test": ("stream", 130363, 10, 0, 4, True),
    "version_test": ("version", 130367, 11, 0, 4, True),
}
SCORED = ("stream_test", "version_test")
GUARDS = ("straight","overlap_hold","rename_hold")

def make_workload(family, seed, rounds, iw, dw, hold):
    rng = Random(seed)
    ptr, ctr, loaded, flag, acc, tmp = rng.sample(range(11,31),6)
    prefix = ["addi x0,x0,0"] * (rng.randrange(1,4) if hold else 0)
    offset = 16*rng.randrange(4,12)
    prefix += [f"addi x{ptr},x0,{offset}", f"addi x{ctr},x0,{rounds}"]
    if family=="diamond":
        # Unrolled two-way control diamonds. Targets/PCs never recur, in contrast
        # to the recurrent back edges and repeating writer groups in the holdout.
        code=[]
        for j in range(rounds):
            code += [f"lw x{loaded},{16*j}(x{ptr})", f"addi x{acc},x{acc},{j+1}",
                     f"andi x{flag},x{loaded},1", f"beq x{flag},x0,left_{j}",
                     f"addi x{acc},x{acc},2", f"jal x0,join_{j}",
                     f"left_{j}: addi x{acc},x{acc},4",f"join_{j}: add x10,x10,x{acc}"]
        code+=["sw x10,908(x0)","ecall"]
    elif family=="pointer":
        # Pointer chase: follow a preloaded descriptor list.
        # The loop's next address and termination both depend on returned data.
        code=[]
        code += [f"visit: lw x{loaded},0(x{ptr})", f"add x{acc},x{acc},x{ptr}",
                 f"addi x{ptr},x{loaded},0",f"bne x{ptr},x0,visit",
                 f"addi x10,x{acc},1"]
        code += [f"addi x10,x10,{k}" for k in (9,-3,7,11,-2,5,13,-1)]
        code += ["sw x10,912(x0)","ecall"]
        links={offset+16*j:(offset+16*(j+1) if j+1<rounds else 0) for j in range(rounds)}
        return assemble_body(prefix+code),iw,dw,links
    elif family=="stream":
        # Count accepted filter buckets and checksum each stream element.
        code = [f"loop: lw x{loaded},0(x{ptr})", f"addi x{ptr},x{ptr},16",
                f"andi x{flag},x{ctr},1", f"addi x{ctr},x{ctr},-1",
                f"addi x{acc},x{acc},5", f"addi x{tmp},x{ctr},13",
                f"bne x{flag},x0,reject", f"add x{acc},x{acc},x{loaded}",
                f"reject: add x10,x{acc},x{tmp}", f"bne x{ctr},x0,loop",
                "sw x10,900(x0)","ecall"]
    else:
        # Build successive versions of one register and choose its committed consumer.
        code = [f"loop: lw x{loaded},0(x{ptr})", f"addi x{tmp},x{ptr},1",
                f"addi x{tmp},x{ctr},3", f"addi x{ptr},x{ptr},16",
                f"addi x{tmp},x{tmp},7", f"andi x{flag},x{ctr},1",
                f"beq x{flag},x0,mix", f"addi x{tmp},x{tmp},-2",
                f"mix: add x{acc},x{acc},x{tmp}", f"add x10,x{acc},x{loaded}",
                f"addi x{ctr},x{ctr},-1", f"bne x{ctr},x0,loop", "sw x10,904(x0)", "ecall"]
    return assemble_body(prefix+code),iw,dw,{offset:rng.randrange(0,1<<30)}

def ppa_cases():
    return {name:make_workload(*fields) for name,fields in SPLITS.items()}

def recovery_case(head, survivors, delay, rs=7, immediate=11, line=256):
    padding = (head-survivors-2)%8
    asm = ["addi x0,x0,0"]*padding + ["start: lw x2,0(x1)"] + ["addi x0,x0,0"]*(survivors-4)
    asm += [f"addi x{rs},x1,{immediate}", f"addi x{rs},x{rs},6", "bne x1,x0,target",
            f"addi x1,x0,{line}", "jal x0,start", f"sw x{rs},772(x0)",
            f"target: addi x10,x{rs},1","sw x10,512(x0)","ecall"]
    return assemble_body(asm),0,delay,{}

def all_cases():
    rows=public_cases() | ppa_cases()
    for head in (0,3):
        for n in (7,8):
            for delay in (0,20):
                rows[f"window_{head}_{n}_{delay}"]=recovery_case(head,n,delay)
    for seed in range(16):
        r=Random(24593+seed)
        rows[f"rename_seed_{seed}"]=recovery_case(r.randrange(8),r.choice((5,6,7,8)),r.randrange(2,26),
                                              r.randrange(12,29),r.randrange(2,56),16*r.randrange(4,21))
    return rows

