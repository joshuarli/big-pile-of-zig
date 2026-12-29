"""Read actual x86_64 native product symbols and stack allocation code, no timing."""
import hashlib,json,pathlib,re,subprocess,sys
REC,PRODUCTS=map(pathlib.Path,sys.argv[1:])
root=REC/"structure"; root.mkdir()
def digest(path):
    return hashlib.file_digest(path.open("rb"),"sha256").hexdigest()
def tool(*args):return subprocess.check_output(args,text=True)
def stack_reservation(prefix):
    probes=[i for i,line in enumerate(prefix) if re.search(r"\bcall\s+.*<__zig_probe_stack>",line)]
    if probes:
        assert len(probes)==1
        p=probes[0]
        assert 0<p<len(prefix)-1
        match=re.search(r"\bmov\s+\$0x([0-9a-f]+),%eax",prefix[p-1])
        assert match and re.search(r"\bsub\s+%rax,%rsp",prefix[p+1])
        return int(match[1],16),True
    # Capture the complete operand first; a negative lookahead after
    # backtrackable whitespace can misclassify an immediate as dynamic.
    reserves=[]
    for line in prefix:
        if match:=re.search(r"\bsub\s+(.+),\s*%rsp\s*$",line):
            operand=match[1].strip()
            immediate=re.fullmatch(r"\$0x([0-9a-f]+)",operand)
            assert immediate,(line,operand)
            reserves.append(int(immediate[1],16))
    return sum(reserves),False
def direct_target(assembly,opcode,target):
    return bool(re.search(r"\b"+opcode+r"\s+\S+\s+<"+re.escape(target)+r">(?:\s|$)",assembly))
def verifier_controls():
    assert stack_reservation(["sub    $0x128,%rsp"])==(296,False)
    assert stack_reservation(["sub $0x10,%rsp","sub       $0x20,%rsp"])==(48,False)
    assert stack_reservation(["sub $0x1,%rax"])==(0,False)
    assert stack_reservation(["mov $0x148d8,%eax","call 2249f00 <__zig_probe_stack>","sub %rax,%rsp"])==(84184,True)
    rejected=0
    for code in (
        ["sub    %rax,%rsp"],
        ["sub    0x8(%r12,%rbx,8),%rsp"],
        ["mov $0x148d8,%eax","call 2249f00 <wrong_stack_probe>","sub %rax,%rsp"],
        ["mov $0x148d8,%eax","call 2249f00 <__zig_probe_stack>","sub %rcx,%rsp"],
        ["call 2249f00 <__zig_probe_stack>"],
    ):
        try: stack_reservation(code)
        except AssertionError: rejected+=1
        else: raise AssertionError(("accepted invalid stack allocation",code))
    assert rejected==5
    target="eval.Machine.runInstructions"
    assert direct_target("call   19368b0 <"+target+">","call",target)
    assert not direct_target("call   19368b0 <"+target+"+0x1>","call",target)
    assert not direct_target("call   19385e0 <eval.Machine.runColdInstructions>","call",target)
    assert not direct_target("lea    19368b0 <"+target+">","call",target)
    print("13 structural-verifier controls: 5 positives, 8 rejections")
verifier_controls()
def symbol(arm,name):
    product=PRODUCTS/arm/"bin/zxsh"
    symbols=tool("nm","-S",str(product))
    exact=[line.split() for line in symbols.splitlines() if line.endswith(" "+name)]
    assert len(exact)==1 and len(exact[0])==4,(arm,name,exact)
    size=int(exact[0][1],16); assert size>0
    assembly=tool("objdump","-d","--disassemble="+name,str(product))
    (root/f"{arm}-{name}.asm").write_text(assembly)
    prefix=assembly.split("<"+name+">:",1)[1].splitlines()[1:25]
    reserve,probe=stack_reservation(prefix)
    return {"symbol":name,"code_bytes":size,"frame_reservation":reserve,"probe":probe,"all_probe_calls":len(re.findall(r"\bcall\s+.*<__zig_probe_stack>",assembly)),"sha256":digest(product)},assembly
baseline,baseasm=symbol("baseline","eval.Machine.runInstructions")
hot,hotasm=symbol("opt","eval.Machine.runInstructions")
cold,coldasm=symbol("opt","eval.Machine.runColdInstructions")
driver,driverasm=symbol("opt","eval.Machine.driveLocal")
# The actual wrapper is reached by driveLocal; no direct cold bypass.
checks={"frozen_original_product":baseline["sha256"]=="ea64efb89961b3d98c944eccf533f36ec6ba6cc5a490c72f74fad8fd80bd4536",
        "frozen_original_large_frame":baseline["probe"] and baseline["frame_reservation"]==84184,
        "thin_frame_no_probe":hot["frame_reservation"]<=4096 and hot["all_probe_calls"]==0 and stack_reservation(hotasm.splitlines())==(hot["frame_reservation"],False),
        "cold_separate":direct_target(hotasm,"(?:call|jmp)","eval.Machine.runColdInstructions"),
        "driver_calls_wrapper":direct_target(driverasm,"call","eval.Machine.runInstructions"),
        "driver_no_direct_cold":not direct_target(driverasm,"(?:call|jmp)","eval.Machine.runColdInstructions")}
receipt={"baseline":baseline,"hot":hot,"cold":cold,"driver":driver,"checks":checks,"accept":all(checks.values()),"scope":"compiled stack/code structure only; no benchmark"}
(root/"receipt.json").write_text(json.dumps(receipt,sort_keys=True,indent=2)+"\n")
print(json.dumps(receipt,sort_keys=True)); assert receipt["accept"]
