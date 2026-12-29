"""Read actual x86_64 native product symbols and stack allocation code, no timing."""
import hashlib,json,pathlib,re,subprocess,sys
REC,PRODUCTS=map(pathlib.Path,sys.argv[1:])
root=REC/"structure"; root.mkdir()
def digest(path):
    return hashlib.file_digest(path.open("rb"),"sha256").hexdigest()
def tool(*args):return subprocess.check_output(args,text=True)
def symbol(arm,name):
    product=PRODUCTS/arm/"bin/zxsh"
    symbols=tool("nm","-S",str(product))
    exact=[line.split() for line in symbols.splitlines() if line.endswith(" "+name)]
    assert len(exact)==1 and len(exact[0])==4,(arm,name,exact)
    size=int(exact[0][1],16); assert size>0
    assembly=tool("objdump","-d","--disassemble="+name,str(product))
    (root/f"{arm}-{name}.asm").write_text(assembly)
    prefix=assembly.split("<"+name+">:",1)[1].splitlines()[1:25]
    probes=[i for i,line in enumerate(prefix) if re.search(r"\bcall\s+.*<__zig_probe_stack>",line)]
    if probes:
        assert len(probes)==1
        p=probes[0]
        match=re.search(r"\bmov\s+\$0x([0-9a-f]+),%eax",prefix[p-1])
        assert match and re.search(r"\bsub\s+%rax,%rsp",prefix[p+1])
        reserve=int(match[1],16)
    else:
        reserves=[int(m[1],16) for line in prefix if (m:=re.search(r"\bsub\s+\$0x([0-9a-f]+),%rsp",line))]
        reserve=sum(reserves)
        assert not any(re.search(r"\bsub\s+(?!\$0x).*%rsp",line) for line in prefix)
    return {"symbol":name,"code_bytes":size,"frame_reservation":reserve,"probe":bool(probes),"all_probe_calls":len(re.findall(r"\bcall\s+.*<__zig_probe_stack>",assembly)),"sha256":digest(product)},assembly
baseline,baseasm=symbol("baseline","eval.Machine.runInstructions")
hot,hotasm=symbol("opt","eval.Machine.runInstructions")
cold,coldasm=symbol("opt","eval.Machine.runColdInstructions")
driver,driverasm=symbol("opt","eval.Machine.driveLocal")
# The actual wrapper is reached by driveLocal; no direct cold bypass.
checks={"frozen_original_product":baseline["sha256"]=="ea64efb89961b3d98c944eccf533f36ec6ba6cc5a490c72f74fad8fd80bd4536",
        "frozen_original_large_frame":baseline["probe"] and baseline["frame_reservation"]==84184,
        "thin_frame_no_probe":hot["frame_reservation"]<=4096 and hot["all_probe_calls"]==0,
        "cold_separate":"<eval.Machine.runColdInstructions>" in hotasm,
        "driver_calls_wrapper":bool(re.search(r"\bcall\s+.*<eval\.Machine\.runInstructions>",driverasm)),
        "driver_no_direct_cold":"<eval.Machine.runColdInstructions>" not in driverasm}
receipt={"baseline":baseline,"hot":hot,"cold":cold,"driver":driver,"checks":checks,"accept":all(checks.values()),"scope":"compiled stack/code structure only; no benchmark"}
(root/"receipt.json").write_text(json.dumps(receipt,sort_keys=True,indent=2)+"\n")
print(json.dumps(receipt,sort_keys=True)); assert receipt["accept"]
