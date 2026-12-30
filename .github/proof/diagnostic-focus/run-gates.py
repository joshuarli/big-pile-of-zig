"""Only the exact residual diagnostic and native controls declared in the plan."""
import hashlib
import importlib.util
import json
import os
import pathlib
import re
import signal
import subprocess
import sys
import tempfile

root=pathlib.Path(sys.argv[1]).resolve(strict=True)
mode=sys.argv[2]
out=pathlib.Path(sys.argv[3])
proof=root/"proof"
checkout=root/"bpoz"
evidence=root/"evidence"
plan=json.loads((proof/"plan.json").read_bytes())
oracle=pathlib.Path((evidence/"oracle.path").read_text().strip())
cand=checkout/"zig-out/bin"
rust=oracle/"target/x86_64-unknown-linux-musl/verification"
gates=plan["gates"]
def require(ok,message):
    if not ok:
        raise ValueError(message)
def digest(p):
    require(p.is_file() and not p.is_symlink(),f"nonregular {p}")
    with p.open("rb") as f:
        return hashlib.file_digest(f,"sha256").hexdigest()
def sha(data):
    return hashlib.sha256(data).hexdigest()
def blob(p):
    data=p.read_bytes()
    return hashlib.sha1(b"blob "+str(len(data)).encode()+b"\0"+data,usedforsecurity=False).hexdigest()
def git(p,*args):
    return subprocess.check_output(["git","-C",str(p),*args],text=True).strip()
def read_json(p):
    def unique(pairs):
        result={}
        for k,v in pairs:
            require(k not in result, f"duplicate JSON key {k}")
            result[k]=v
        return result
    return json.loads(p.read_bytes(),object_pairs_hook=unique)
def write_json(p,value):
    p.write_text(json.dumps(value,indent=2,ensure_ascii=False)+"\n")
def sums(path):
    rows=[line.split() for line in path.read_text().splitlines()]
    require(len(rows)==len({row[1] for row in rows}),"digest list duplicates")
    return {name:hash_value for hash_value,name in rows}

products=sums(evidence/"products.sha256")
refs=sums(evidence/"reference-products.sha256")
admitted=read_json(evidence/"graph-admission.json")
require(mode in {"grouped","closed","text","native"},"unknown scope")
require(root==pathlib.Path("/srv/bpoz-q") and out.parent==root/"work" and not out.exists() and not out.is_symlink(), "private output")
require(os.geteuid()==os.getegid()==1000 and "CapEff:\t0000000000000000" in pathlib.Path("/proc/self/status").read_text(),"fixture authority")
require(out.parent.stat().st_uid==os.getuid() and out.parent.stat().st_mode&0o777==0o700,"private work parent")
out.mkdir(mode=0o700)

def verify():
    require(set(products)=={"zxsh","zxsht","xsh-test-helper"} and refs==plan["reference"]["products"] and admitted["source"]==plan["source"] and admitted["tree"]==plan["tree"] and admitted["products"]==products and admitted["reference"]==refs,"admitted triplet")
    for base,sums_map in ((cand,products),(rust,refs)):
        for name,expected in sums_map.items():
            require(digest(base/name)==expected,f"product changed {name}")
    require(git(checkout,"rev-parse","HEAD")==plan["source"] and git(checkout,"rev-parse","HEAD^{tree}")==plan["tree"] and git(oracle,"rev-parse","HEAD")==plan["reference"]["revision"],"source identity")
    require(not git(checkout,"status","--porcelain","--untracked-files=all") and not git(oracle,"status","--porcelain","--untracked-files=all"),"dirty source")
verify()

def env_for(directory,base):
    directory.mkdir(mode=0o700)
    home,tmp=directory/"home",directory/"tmp"
    home.mkdir(mode=0o700);tmp.mkdir(mode=0o700)
    return {"HOME":str(home),"TMPDIR":str(tmp),"PATH":f"{base}:/usr/local/bin:/usr/bin:/bin","LC_ALL":"C","XSH_PREPARED_CACHE":"off"}

def run(tool,args,cwd,env,receipt,data=None,timeout=30):
    receipt.mkdir(mode=0o700)
    argv=[str(tool),*map(str,args)]
    write_json(receipt/"argv.json",argv)
    write_json(receipt/"env.json",env)
    proc=subprocess.Popen(argv,cwd=cwd,env=env,stdin=subprocess.PIPE if data is not None else subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.PIPE,start_new_session=True)
    timed_out=False
    try:
        stdout,stderr=proc.communicate(input=data,timeout=timeout)
    except subprocess.TimeoutExpired:
        timed_out=True
        try: os.killpg(proc.pid,signal.SIGKILL)
        except ProcessLookupError: pass
        stdout,stderr=proc.communicate()
    (receipt/"stdout").write_bytes(stdout);(receipt/"stderr").write_bytes(stderr)
    status=124 if timed_out else proc.returncode
    (receipt/"status").write_text(str(status)+"\n")
    return {"status":status,"stdout":stdout.decode("utf-8",errors="strict"),"stderr":stderr.decode("utf-8",errors="strict"),"watchdog":timed_out}

def diagnostics(row):
    return [json.loads(line) for line in row["stdout"].splitlines() if line]
def label_key(d):
    return d["code"],[l["text"] for l in d["labels"] if l["style"]=="primary"]
def strict_fields(row):
    return {key:row[key] for key in ("status","stdout","stderr")}
rows=[]
def publish(id,contract,accepted,details):
    row={"id":id,"contract":contract,"accepted":bool(accepted),**details}
    rows.append(row)
    with (out/"rows.jsonl").open("a",encoding="utf-8") as f:
        f.write(json.dumps(row,ensure_ascii=False)+"\n")
    print(id,contract,"PASS" if accepted else "FAIL",flush=True)

with tempfile.TemporaryDirectory(dir=root/"work",prefix=mode+"-private-") as w:
    work=pathlib.Path(w)
    if mode in {"grouped","closed"}:
        spec=gates["grouped"] if mode=="grouped" else gates["closed_payload"]
        pin=proof/("grouped-oracle.json" if mode=="grouped" else "closed-oracle.json")
        require(blob(pin)==spec["oracle"]["blob"],"exact checker oracle")
        original=read_json(pin)
        lookup=original["cases"] if mode=="grouped" else {c["id"]:c for c in original["controls"]}
        expected_ids=["exact7","exact8","exact9","exact10"] if mode=="grouped" else ["closed-int-unit","closed-int-nested","closed-int-string","ordinary-int-unit","ordinary-int-string","closed-uint-unit","closed-uint-valid","closed-int-valid","closed-int-unknown","closed-int-named","ordinary-named-int"]
        require([r["id"] for r in spec["rows"]]==expected_ids,"focused checker ids")
        require(len(lookup)==(26 if mode=="grouped" else 11),"oracle denominator")
        for idx,row in enumerate(spec["rows"]):
            original_row=lookup[row["id"]]
            data=original_row["source"].encode()
            expect=original_row if mode=="grouped" else original_row["reference"]
            require(sha(data)==row["sha256"]==original_row["sha256"] and expect["status"]==row["status"],"source pin")
            case=work/f"check-{idx}"
            case.mkdir(mode=0o700)
            receipt=out/row["id"]
            receipt.mkdir(mode=0o700)
            (receipt/"source.xsh").write_bytes(data)
            obs=[]
            for arm,base,name in (("rust",rust,"xsht"),("candidate",cand,"zxsht")):
                environment=env_for(case/arm,base)
                result=run(base/name,spec["command"],case,environment,receipt/arm,data=data)
                obs.append((result,diagnostics(result)))
            (a,ad),(b,bd)=obs
            calibrated=not a["watchdog"] and a["status"]==expect["status"] and ad==expect["diagnostics"]
            if mode=="grouped" and row["id"]=="exact7":
                accepted=calibrated and not b["watchdog"] and b["status"]==2 and len(bd)>0 and bd[0]==ad[0] and not any(d["code"]=="zxsh.unsupported" for d in bd)
                contract="exact grouped comma primary only; secondary cascade remains characterized hold"
            elif mode=="closed" and original_row["scope"]=="ordinary-preexisting-span-hold":
                accepted=calibrated and not b["watchdog"] and b["status"]==2 and [label_key(d) for d in bd]==[label_key(d) for d in ad] and not any(d["code"]=="zxsh.unsupported" for d in bd)
                contract="ordinary refusal only; exact code/primary label, coordinates explicitly held"
            else:
                accepted=calibrated and not b["watchdog"] and b["status"]==a["status"] and bd==ad
                contract="full ordered JSON diagnostics/status exact"
            publish(row["id"],contract,accepted,{"calibrated":calibrated,"reference_status":a["status"],"candidate_status":b["status"],"reference_diagnostics":ad,"candidate_diagnostics":bd,"source_sha256":sha(data)})
        if mode=="closed":
            # Also replay the exact sole actual failed row from the 85-row
            # direct interpreter gate, not a checker-only substitute.
            pin=proof/"spread-receipt.json"
            spec=gates["closed_payload"]["prior_actual_failed_direct"]
            require(blob(pin)==spec["receipt"]["blob"],"spread receipt")
            originals=read_json(pin)["poison_followup"]["strict_negative_controls"]
            selected=[r for r in originals if r["id"]=="typed-direct-unit-pipeline"]
            require(len(selected)==1 and spec["id"]=="poison-strict_negative_controls/typed-direct-unit-pipeline","only failed spread row")
            row=selected[0]; data=row["source"].encode()
            require(sha(data)==row["sha256"]==spec["source_sha256"],"spread source")
            receipt=out/"typed-direct-unit-pipeline"
            receipt.mkdir(mode=0o700)
            (receipt/"source.xsh").write_bytes(data)
            norm=[]
            for arm,base,name in (("rust",rust,"xsh"),("candidate",cand,"zxsh")):
                case=work/f"spread-{arm}";case.mkdir(mode=0o700)
                script=case/"case.xsh";script.write_bytes(data)
                obs=run(base/name,[script],case,env_for(case/"env",base),receipt/arm)
                require(digest(script)==row["sha256"],"spread source changed")
                strict=strict_fields(obs)
                strict["stderr"]=strict["stderr"].replace(str(script),"<script>").replace(str(base/name),"<reference-product>")
                norm.append((strict,obs["watchdog"]))
            want={k:row[k] for k in ("status","stdout","stderr")}
            calibrated=norm[0]==(want,False)
            accepted=calibrated and norm[1]==(want,False)
            publish(spec["id"],"strict original direct interpreter status/stdout/stderr",accepted,{"calibrated":calibrated,"source_sha256":sha(data),"reference":norm[0][0],"candidate":norm[1][0]})
    elif mode=="text":
        spec=gates["text"]; pin=proof/"text-pattern-selection.json"
        require(blob(pin)==spec["manifest"]["blob"],"text oracle")
        original=read_json(pin); selected=[r for r in original["direct"] if r["id"]=="original-08"]
        require(len(selected)==1 and selected[0]==spec["row"],"only exact text original08")
        row=selected[0]; data=row["source"].encode()
        require(sha(data)==row["sha256"],"text source")
        case=work/"same-source-path";case.mkdir(mode=0o700)
        script=case/"case.xsh";script.write_bytes(data)
        (out/"source.xsh").write_bytes(data)
        norm=[]
        for arm,base,name,runner in (("rust",rust,"xsh","xsht"),("candidate",cand,"zxsh","zxsht")):
            armroot=work/arm;armroot.mkdir(mode=0o700)
            aliases=armroot/"bin";aliases.mkdir(mode=0o700)
            for alias,target in (("xsh",name),("xsht",runner),("xsh-test-helper","xsh-test-helper")):
                (aliases/alias).symlink_to(base/target)
            environment=env_for(armroot/"env",base)
            environment["PATH"]=str(aliases)
            obs=run(base/name,[script],case,environment,out/arm)
            require(digest(script)==row["sha256"],"text source changed")
            strict=strict_fields(obs)
            for field in ("stdout","stderr"):
                strict[field]=strict[field].replace(str(script),"<SOURCE>")
            norm.append((strict,obs["watchdog"]))
        calibrated=norm[0]==(row["expected"],False)
        accepted=calibrated and norm[1]==(row["expected"],False)
        publish("original-08","strict interpreter path-only normalization",accepted,{"calibrated":calibrated,"source_sha256":sha(data),"reference":norm[0][0],"candidate":norm[1][0]})
    else:
        # Same actual verified regular-copy and watchdog machinery that
        # admitted previous retained artifact replay; no hardlinks or full-file selection.
        require(blob(proof/"zxsh-parity.py")==plan["build"]["previous_driver"]["native_copy_blob"],"copy helper identity")
        spec=importlib.util.spec_from_file_location("zxsh_diag_focus_parity",proof/"zxsh-parity.py")
        require(spec is not None and spec.loader is not None,"parity module")
        parity=importlib.util.module_from_spec(spec);sys.modules[spec.name]=parity;spec.loader.exec_module(parity)
        parity.bind_native_copy_pins({cand/name:digest for name,digest in products.items()})
        tools=parity.native_tools(cand/"zxsht",work/"candidate-tools")
        reference_tools={"xsht":rust/"xsht","xsh":rust/"xsh","xsh-test-helper":rust/"xsh-test-helper"}
        selected=gates["native_exact"]["selected"]
        require(len(selected)==len({row["id"] for row in selected})==4,"four exact original IDs")
        for i,row in enumerate(selected):
            id=row["id"]; path=id.partition("::")[0]
            require(git(oracle,"hash-object",path)==row["fixture_blob"]==plan["reference"]["fixture_blobs"][path],"original fixture")
            source=(oracle/path).read_bytes()
            receipt=out/f"native-{i}";receipt.mkdir(mode=0o700)
            (receipt/"source.xsh").write_bytes(source)
            arms=[]
            for arm,arm_tools in (("rust",reference_tools),("candidate",tools)):
                case=work/f"native-{i}-{arm}";case.mkdir(mode=0o700)
                ids=case/"ids.json";write_json(ids,[id])
                events=case/"events.jsonl"
                cmd=["test","--jobs","1","--exact-ids-file",str(ids),"--events-jsonl",str(events)]
                # Both roots receive only the original file. The interpreter
                # PATH aliases are handled by the original proof observe_tool.
                staged={path:source}
                c=parity.Case(id,"xsh:"+path,[],{"XSH_PREPARED_CACHE":"off"})
                obs=parity.observe_tool(arm_tools["xsht"],cmd,c,staged,case/"project",180,tools=arm_tools)
                arm_out=receipt/arm;arm_out.mkdir(mode=0o700)
                write_json(arm_out/"argv.json",[str(arm_tools["xsht"]),*cmd])
                (arm_out/"ids.json").write_bytes(ids.read_bytes())
                (arm_out/"stdout").write_bytes(obs.stdout);(arm_out/"stderr").write_bytes(obs.stderr)
                term=None if obs.termination is None else [obs.termination.kind,obs.termination.value]
                write_json(arm_out/"termination.json",{"termination":term,"problems":obs.problems,"watchdog_only":obs.watchdog_only,"runner_pid":obs.runner_pid})
                require((case/"project"/path).read_bytes()==source,"original staged fixture changed")
                ok=False
                if events.is_file() and not events.is_symlink():
                    raw=events.read_bytes()
                    (arm_out/"events.jsonl").write_bytes(raw)
                    try:
                        data=[json.loads(line) for line in raw.splitlines()]
                        ok=(term==["exit",0] and not obs.problems and not obs.watchdog_only
                            and len(data)==4 and [x["event"] for x in data]==["run_started","case_started","case_finished","run_finished"]
                            and len({x["run_id"] for x in data})==1 and bool(data[0]["run_id"]) and all(x["schema"]==1 for x in data)
                            and data[0]["selected"]==[id] and data[0]["workers"]==1 and data[1]["case_id"]==data[2]["case_id"]==id
                            and data[2]["outcome"]=="passed" and data[3]["selected"]==data[3]["completed"]==1 and data[3]["status"]==0
                            and data[3]["counts"]=={"passed":1,"failed":0,"skipped":0,"timed_out":0,"cancelled":0,"not_executed":0})
                    except (KeyError,ValueError,TypeError,IndexError):
                        ok=False
                arms.append({"arm":arm,"accepted":bool(ok),"termination":term,"problems":obs.problems,"watchdog_only":obs.watchdog_only})
            publish(id,"actual unchanged exact original native ID both passed",all(a["accepted"] for a in arms),{"fixture_blob":row["fixture_blob"],"arms":arms})
verify()
expected={"grouped":4,"closed":12,"text":1,"native":4}[mode]
require(len(rows)==expected and len({r["id"] for r in rows})==expected,"scope denominator")
accepted=all(r["accepted"] for r in rows)
write_json(out/"result.json",{"source":plan["source"],"tree":plan["tree"],"scope":mode,"rows":rows,"attempted":expected,"accepted":accepted,"products":products,"reference":refs,"product_hashes_unchanged":True,"classification":"focused diagnostic qualification only, no promotion"})
sys.exit(0 if accepted else 1)
