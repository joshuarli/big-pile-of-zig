#!/usr/bin/env python3
"""Verify the actual native prepare-only unit's compiler and emitted IR receipt."""
import hashlib
import json
from pathlib import Path
import re
import shlex
import sys
from collections import Counter

SOURCE = "5ee042e7683b5ac840a85c9e51861c78fa4cbb91"
TREE = "fcfffcc3754b413d4b8f4271593ea3453d81dcd4"
FIXTURES = {
    "counter-byte-at": [
        146,
        "288e027f01756642546630452ada9be1bb2553a4e55256309859aacd75187e9d",
        "indexed"
    ],
    "counter-byte-iter": [
        101,
        "452e4276e9b03c88439bbe254f816439deb861b8424774e082729607b73bef1d",
        "direct"
    ],
    "counter-range-sum": [
        74,
        "7dc5d46cc3b0d34bb1c48aa8b1da3a269c77a24f0ce3ccc55b1ddea913199c55",
        "range"
    ],
    "d1-range": [
        68,
        "76b737350ffe028236f0d931abe4bd1f23a814d2878e186100c2e5139347b9d2",
        "range"
    ],
    "d1-byte-iter": [
        87,
        "23853d9db173d48b29fed280c183fc047fdf5c12fcf671867982bde8926aa473",
        "direct"
    ],
    "d1-byte-at": [
        130,
        "efbbf72a64470f7c020fc1360a952646197b3adaa704de4703a741e026d25a24",
        "indexed"
    ]
}
NAMES = (
    "scalar tracelet actual direct byte programs",
    "scalar tracelet actual range programs",
    "scalar tracelet actual indexed byte programs",
)
EXPECTED_NAMES = {"scalar_plan_lowered_test.test."+n for n in NAMES} | {"zxsh.test_0"}
PINNED = "54e29a48fdfb0bc37d4252742b8a9d21112e9f7a1e578236dd321a022e6a5a35"
NONE = 4294967295
# Exact builtin type indexes from the source's enum Type.
INT, BOOL = 1, 2

def require(ok, message):
    if not ok:
        raise AssertionError(message)

def sha(p):
    with p.open("rb") as f:
        return hashlib.file_digest(f,"sha256").hexdigest()

def only(argv, opt):
    values=[argv[i+1] for i,a in enumerate(argv) if a==opt and i+1<len(argv)]
    require(len(values)==1,(opt,values))
    return values[0]

def compiler_args(e, source):
    commands=[]
    for line in (e/"unit.build.log").read_text().splitlines():
        if not line.startswith("info(verbose): "):
            continue
        argv=shlex.split(line.removeprefix("info(verbose): "))
        if len(argv)>1 and argv[1]=="test":
            commands.append(argv)
        if len(argv)>1 and argv[1]=="build-exe":
            require(not any(a=="--name" and i+1<len(argv) and argv[i+1] in ("zxsh","zxsht","xsh-test-helper")
                            for i,a in enumerate(argv)),"unexpected product build")
        require("test_paths" not in argv and not any(a.startswith("-Mtest_paths=") for a in argv),
                "unexpected product test_paths")
    require(len(commands)==1,"not one exact actual test compile")
    argv=commands[0]
    require(sha(Path(argv[0]))==PINNED and only(argv,"--name")=="scalar-tracelet-lowered-unit",
            "wrong pinned compiler or test artifact")
    roots=[i for i,a in enumerate(argv) if a.startswith("-Mroot=")]
    require(len(roots)==1,"wrong actual root")
    ri=roots[0]
    require(not any(a.startswith("-M") for a in argv[2:ri]) and only(argv[2:ri],"-target")=="x86_64-linux-musl" and
            argv[2:ri].count("-Osafe")==1 and not any(a.startswith("-O") and a!="-Osafe" for a in argv[2:ri]),
            "wrong actual root target/profile")
    root=Path(argv[ri].removeprefix("-Mroot="))
    if not root.is_absolute():
        root=source/"apps/zxsh"/root
    require(root.resolve()==(source/"apps/zxsh/src/scalar_plan_lowered_test.zig").resolve(),"wrong actual test root")
    require([argv[i+1] for i,a in enumerate(argv) if a=="--test-filter"]==["scalar tracelet actual"],
            "wrong actual test filter")
    imported=[argv[i+1] for i,a in enumerate(argv[2:ri],2) if a=="--dep"]
    expected=["compress","archive","cpio","datetime","digest","ini","csv","yaml","toml","json","net","patch","http","stdx","tls",
              "tls_nonblocking","posix-regex","sys","process","regex","rootfs","zio","sqlite","ssh","text","trust","walk","zxsh_options","xsh_api"]
    require(imported==expected,"actual root imports differ from original app")
    start=ri+1
    bounded={"kernels_x86_ssse3=../../libs/regex/donor/src/kernels/x86_ssse3.zig",
             "kernels_x86_avx2=../../libs/regex/donor/src/kernels/x86_avx2.zig",
             "walker=../../libs/walk/src/walker.zig"}
    targets=[]
    for i in range(start,len(argv)):
        if not argv[i].startswith("-M"): continue
        mod=argv[i][2:].split("=",1)[0]
        vals=[argv[j+1] for j in range(start,i) if argv[j]=="-target"]
        require(len(vals)<=1,(mod,vals))
        if vals:
            require(vals[0]=="x86_64-linux-musl" or
                    (argv[i][2:] in bounded and vals[0]=="x86_64-linux.5.10...7.2-musl"),(mod,vals))
            targets.append((mod,vals[0]))
        start=i+1
    require("-target" not in argv[start:],"unbound dependency target token")
    (e/"actual-compiler-argv.json").write_text(json.dumps(argv,indent=2)+"\n")
    (e/"dependency-targets.json").write_text(json.dumps(targets,indent=2)+"\n")
    return argv

def records(raw):
    cases={}
    names=[]
    for line in raw.splitlines():
        if line.startswith("SP_"):
            parts=line.split()
            kind=parts[0].removeprefix("SP_")
            pairs=[word.split("=",1) for word in parts[1:]]
            require(all(len(p)==2 for p in pairs),"invalid receipt row")
            row=dict(pairs)
            require(len(row)==len(pairs) and row.get("case") in FIXTURES,"invalid case identity")
            case=row.pop("case")
            cases.setdefault(case,{}).setdefault(kind,[]).append(row)
        else:
            m=re.fullmatch(r"([0-9]+)/([0-9]+) (.+?)\.\.\.(?:OK)?",line)
            if m:
                require(int(m[1])==len(names)+1 and int(m[2])==4,"wrong actual test denominator")
                names.append(m[3])
    return cases,names

def one(c,key):
    items=c.get(key,[])
    require(len(items)==1,"missing or duplicate "+key)
    return items[0]

def n(r,k):
    return int(r[k])

def unique(rows, keys):
    out={tuple(n(r,k) for k in keys):r for r in rows}
    require(len(out)==len(rows),"duplicate actual row "+str(keys))
    return out

def verify_case(case,c,fixture):
    header=one(c,"CASE")
    size,digest,shape=fixture
    require(header=={"bytes":str(size),"sha256":digest,"shape":shape},"actual embedded source differs")
    pr=one(c,"PROGRAM")
    require(one(c,"VERIFY")=={"result":"ok"} and not c.get("REJECTION") and not c.get("RESULT"),
            "actual prepare/verifier not accepted")
    functions=unique(c.get("FUNCTION",[]),["fi"])
    slots=unique(c.get("SLOT",[]),["fi","at"])
    globals_=unique(c.get("GLOBAL",[]),["at"])
    rows=unique(c.get("ROW",[]),["fi","pc"])
    require(set(functions)=={(i,) for i in range(n(pr,"functions"))} and
            len(slots)==n(pr,"slots") and len(rows)==n(pr,"rows") and
            set(globals_)=={(i,) for i in range(n(pr,"globals"))},"actual whole program denominator")
    offset=slot_offset=0
    explicit=[]
    entries=[]
    for (fi,),func in sorted(functions.items()):
        require(n(func,"code_start")==offset and n(func,"slots_start")==slot_offset,"noncontiguous actual code/slot ranges")
        offset+=n(func,"code_len")
        slot_offset+=n(func,"slots_len")
        if func["kind"]=="entry": entries.append(fi)
        for at in range(n(func,"slots_len")): require((fi,at) in slots,"missing actual slot")
        for pc in range(n(func,"code_len")):
            r=rows[(fi,pc)]
            require(n(r,"checkpoint") in (0,1),"wrong checkpoint")
            sp=n(r,"span")
            require((sp==NONE and n(r,"start")==n(r,"end")==NONE) or
                    (sp<n(pr,"spans") and n(r,"start")<=n(r,"end")), "bad span")
            if r["op"]=="branch":
                explicit.extend([(fi,pc,n(r,"b"),"branch-true"),(fi,pc,n(r,"c"),"branch-false")])
            elif r["op"]=="jump": explicit.append((fi,pc,n(r,"a"),"jump"))
    require(offset==n(pr,"rows") and slot_offset==n(pr,"slots") and len(entries)==1,"wrong complete function ranges")
    require(all(t<n(functions[(fi,)],"code_len") for fi,_,t,_ in explicit),"bad explicit CFG target")
    edges=[(n(r,"fi"),n(r,"from"),n(r,"to"),r["kind"]) for r in c.get("EDGE",[])]
    require(Counter(edges)==Counter(explicit),"actual explicit CFG edge inventory differs")
    fi=entries[0]
    f=functions[(fi,)]
    canon=unique(c.get("CANONICAL",[]),["fi","pc"])
    plans=unique(c.get("PLAN",[]),["fi","first"])
    require(not set(canon)&set(plans) and set(canon)|set(plans)=={(fi,pc) for pc in range(n(f,"code_len"))},
            "incomplete plan or canonical PC inventory")
    loops=[(t,pc) for ff,pc,t,k in explicit if ff==fi and k=="jump" and t<pc]
    require(len(loops)==1,"actual source does not have one backward jump")
    top,last=loops[0]
    counts=Counter()
    covered=set()
    saved=0
    for (_fi,first),plan in sorted(plans.items()):
        count=n(plan,"count")
        stop=first+count
        interval=set(range(first,stop))
        require(plan["original"]=="1" and not covered&interval and top<=first<stop<=last+1,
                "plan does not borrow exact nonoverlapping loop rows")
        require(all((fi,i) in canon for i in range(first+1,stop)) and
                not any(ff==fi and first<t<stop for ff,_,t,_ in edges),"middle plan entry")
        covered|=interval
        r=[rows[(fi,i)] for i in range(first,stop)]
        op=[x["op"] for x in r]
        kind=plan["kind"]
        def typ(i): return n(slots[(fi,i)],"type")
        if kind=="compare_branch":
            require(count==2 and op[0] in ("lt","ne") and op[1]=="branch" and
                    typ(n(r[0],"a"))==BOOL and typ(n(r[0],"b"))==typ(n(r[0],"c"))==INT and
                    len({n(r[0],k) for k in "abc"})==3 and n(r[1],"a")==n(r[0],"a") and
                    n(r[1],"b")==first+2 and n(r[1],"c")>first+2,"actual compare motif differs")
        elif kind=="checked_global_add":
            require(op==["check_global_write","load_global","add","store_global"] and
                    n(r[0],"a")==n(r[1],"b")==n(r[3],"a") and n(r[1],"a")==n(r[2],"b") and
                    n(r[2],"a")==n(r[3],"b") and len({n(r[2],k) for k in "abc"})==3 and
                    n(globals_[(n(r[0],"a"),)],"type")==INT and all(typ(n(r[2],k))==INT for k in "abc") and
                    all(n(x,"span")!=NONE for x in r[:3]),"actual checked global motif differs")
        elif kind=="step_jump":
            require(count==2 and op[0] in ("inc","add") and op[1]=="jump" and
                    n(r[0],"a")==n(r[0],"b") and typ(n(r[0],"a"))==INT and n(r[0],"span")!=NONE and
                    n(r[1],"a")<first and (op[0]=="inc" or (n(r[0],"c")!=n(r[0],"a") and typ(n(r[0],"c"))==INT)),
                    "actual step motif differs")
        else: raise AssertionError("unknown plan kind")
        counts[kind]+=1
        saved+=count-1
    required=Counter(compare_branch=1,checked_global_add=2) if shape=="indexed" else Counter(compare_branch=1,checked_global_add=1,step_jump=1)
    require(counts==required,"actual recognized loop motif inventory differs")
    length=last-top+1
    front=length-saved
    if shape!="indexed": require((length,front)==(11,6),"actual direct/range structural count differs")
    su=one(c,"SUMMARY")
    require(su=={"loops":"1","top":str(top),"last":str(last),"static_rows":str(length),
                "compare":str(counts["compare_branch"]),"global":str(counts["checked_global_add"]),
                "step":str(counts["step_jump"]),"front_entries":str(front),"disposition":"admitted"},"actual summary differs")
    return {"shape":shape,"functions":len(functions),"program_rows":len(rows),"loop_rows":length,
            "front_entries_static":front,"plans":dict(counts),"explicit_edges":len(edges)}

def main():
    e,source,binary=map(Path,sys.argv[1:])
    result={"disposition":"HOLD","source":SOURCE,"tree":TREE,"scope":"actual prepare+verify only; no evaluator/application execution or timing"}
    try:
        require((e/"unit.build.status").read_text()=="0\n","build did not pass")
        require((e/"source-before.sha256").read_bytes()==(e/"source-after.sha256").read_bytes(),"source changed")
        require((e/"source.revision").read_text().strip()==SOURCE and (e/"source.tree").read_text().strip()==TREE,"wrong source receipt")
        for name,(size,digest,_) in FIXTURES.items():
            fixture=source/"apps/zxsh/src/scalar_plan_lowered_fixtures"/(name+".xsh")
            require(fixture.stat().st_size==size and sha(fixture)==digest,"wrong exact fixture")
        elf=(e/"unit.elf").read_text()
        require("ELF64" in elf and "Advanced Micro Devices X86-64" in elf and not re.search(r"\bINTERP\b|\(NEEDED\)",elf),"wrong unit ABI")
        digest=sha(binary)
        require(all((e/f).read_text().split()[0]==digest for f in ("unit.binary.sha256","unit.binary.after.sha256")),"unit binary changed")
        compiler_args(e,source)
        raw=(e/"unit.run.log").read_text()
        cases,names=records(raw)
        result.update({"raw_log_sha256":sha(e/"unit.run.log"),"binary_sha256":digest,"actual_case_names":sorted(cases),"actual_test_names":names,
                       "raw_case_summaries":{k:v.get("SUMMARY",[]) for k,v in cases.items()}})
        require(set(cases)==set(FIXTURES),"missing actual source cases")
        result["cases"]={k:verify_case(k,c,FIXTURES[k]) for k,c in sorted(cases.items())}
        require((e/"unit.run.status").read_text()=="0\n" and
                len(names)==4 and set(names)==EXPECTED_NAMES and raw.splitlines()[-1]=="All 4 tests passed.","actual focused unit did not pass")
        result["disposition"]="PASS_ACTUAL_LOWERED_RECOGNITION_ONLY"
    except (AssertionError,KeyError,ValueError,IndexError,FileNotFoundError) as err:
        result["refusal"]=str(err)
        raise
    finally:
        (e/"result.json").write_text(json.dumps(result,indent=2,sort_keys=True)+"\n")
        print(json.dumps(result,indent=2,sort_keys=True))

if __name__=="__main__":
    main()
