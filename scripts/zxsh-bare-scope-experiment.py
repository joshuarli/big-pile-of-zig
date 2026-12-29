#!/usr/bin/env python3
"""One-change bare entry-scope leave experiment: exact behavior, then bounded native timing."""
import hashlib,json,os,pathlib,random,select,signal,statistics,subprocess,sys,tempfile,time
REC=pathlib.Path(sys.argv[1]); PRODS=pathlib.Path(sys.argv[2])
sys.path.insert(0,sys.argv[3])
from zxsh_native import require_musl,require_static_linux
ROOT=REC/"bare-entry-scope"; ROOT.mkdir(); WORK=ROOT/"scripts"; WORK.mkdir()
EXEC=ROOT/"executable"/"zxsh"; EXEC.parent.mkdir()
for arm in ("baseline","opt"):
    for name in ("zxsh","zxsht","xsh-test-helper"):
        (require_static_linux if name=="xsh-test-helper" else require_musl)(PRODS/arm/"bin"/name)
def sha(data):return hashlib.sha256(data).hexdigest()
def save(p,obj):p.write_text(json.dumps(obj,sort_keys=True,indent=2)+"\n")
def case(name,text,data=b"",out=b"",status=0,diagnostic=None):
    path=WORK/(name+".xsh");path.write_text(text)
    return name,path,data,out,status,diagnostic
controls=[
    case("length-only",'let data = io.stdin_bytes()?\nassert data.len() == 3\n',b"abc"),
    case("global-byte-at-only",'let data = io.stdin_bytes()?\nassert (data.byte_at(0) ?? -1) == 97\n',b"abc"),
    case("str-length-only",'let text = io.stdin_text()?\nassert text.byte_len() == 3\n',b"abc"),
    case("local-existing-slot",'pure read(data: Bytes) -> Int { data.byte_at(0) ?? -1 }\nlet input = io.stdin_bytes()?\nassert read(input) == 97\n',b"abc"),
    case("optional-unwrap",'var maybe: Bytes? = io.stdin_bytes()?\nassert (maybe?.byte_at(0) ?? -1) == 97\nmaybe = null\nassert (maybe?.byte_at(0) ?? -1) == -1\n',b"abc"),
    case("byte-index-mutation",'var data = io.stdin_bytes()?\nproc change() -> Int { data = bytes.concat([b"z", b"q"]); 0 }\nassert (data.byte_at(change()) ?? -1) == 97\nassert (data.byte_at(0) ?? -1) == 122\nassert data.len() == 2\n',b"abc"),
    case("str-index-mutation",'var text = io.stdin_text()?\nproc change() -> Int { text = "z"; 0 }\nassert (text.byte_at(change()) ?? -1) == 97\nassert (text.byte_at(0) ?? -1) == 122\n',b"abc"),
    case("local-alias-mutation",'proc read(input: Bytes) -> Int {\n  var data = input\n  let held = data\n  let got = data.byte_at({ data = b"z"; 0 })\n  assert (held.byte_at(0) ?? -1) == 97\n  assert (data.byte_at(0) ?? -1) == 122\n  got ?? -1\n}\nlet input = io.stdin_bytes()?\nassert read(input) == 97\n',b"abc"),
    case("owned-replacement",'var data = io.stdin_bytes()?\nlet held = data\nfor i in range(128) {\n  assert (data.byte_at(0) ?? -1) == (if i == 0 { 97 } else { 122 })\n  data = bytes.concat([b"z", b"q"])\n}\nassert (held.byte_at(0) ?? -1) == 97\n',b"abc"),
    case("bytes-valid-oob",'let data = io.stdin_bytes()?\nassert data.len() == 3\nassert data.byte_at(-1) == null\nassert data.byte_at(3) == null\nassert (data.byte_at(2) ?? -1) == 99\n',b"abc"),
    case("str-valid-oob",'let text = io.stdin_text()?\nassert text.byte_len() == 3\nassert (text.byte_at(0) ?? -1) == 195\nassert (text.byte_at(1) ?? -1) == 169\nassert (text.byte_at(2) ?? -1) == 120\nassert text.byte_at(-1) == null\nassert text.byte_at(3) == null\n',"éx".encode()),
    case("bad-index-diagnostic",'let data = io.stdin_bytes()?\nlet invalid = data.byte_at("bad")\n',b"abc",status=2),
    case("hook-mutates",'var data = io.stdin_bytes()?\non TERM [io] { data = b"z"; print '+chr(36)+'{data.byte_at(0) ?? -1}; exit 0 }\nproc stop() [process, error] -> Result[Int] { process.kill(process.current_pid()?, signal: "TERM")?; Ok(0) }\nlet answer = data.byte_at(stop()?)\nprint "no"\n',b"abc",out=b"122\n",status=0),
    case("deadline-index",'var data = io.stdin_bytes()?\nproc slow() [time, error] -> Result[Int] { time.sleep(1s)?; Ok(0) }\nlet late: Result[Int] = within 20ms { data.byte_at(slow()?) ?? -1 }\nassert late is Err(_)\n',b"abc"),
    case("term-index",'var data = io.stdin_bytes()?\nproc stop() [process, error] -> Result[Int] { process.kill(process.current_pid()?, signal: "TERM")?; Ok(0) }\nlet _: Result[Unit] = try {\n  errdefer { print "e" }\n  let answer = data.byte_at(stop()?)\n}\nprint "no"\n',b"abc",out=b"e\n",status=3),
]
controls.extend((
    case("bare-break-continue","var total = 0\nfor i in range(8) {\n  if i == 1 { continue }\n  if i == 5 { break }\n  total += i\n}\nassert total == 9\n",out="".encode(),status=0),
    case("root-cleanup","defer { print \"root\" }\nfor i in range(3) { defer { print ${i} }; print \"body\" }\nprint \"after\"\n",out="body\n0\nbody\n1\nbody\n2\nafter\nroot\n".encode(),status=0),
    case("error-cleanup","defer { print \"root\" }\nfor i in range(3) {\n  defer { print \"body-defer\" }\n  errdefer { print \"body-error\" }\n  assert i < 1\n}\nprint \"after\"\n",out="body-defer\nbody-error\nbody-defer\nroot\n".encode(),status=3,diagnostic=b"AssertionError.Failed: assertion failed: i < 1"),
    case("nested-value","var total = 0\nfor i in range(3) {\n  let chosen = if i < 2 { 10 } else { 20 }\n  if chosen > 0 { for j in range(2) { total += chosen + j } }\n}\nassert total == 83\n",out="".encode(),status=0),
    case("return-cleanup","proc picked() [io] -> Int {\n  for i in range(5) { defer { print ${i} }; if i == 2 { return i } }\n  -1\n}\nassert picked() == 2\n",out="0\n1\n2\n".encode(),status=0),
    case("break-value-loop","var visits = 0\nlet found = loop {\n  visits += 1\n  if visits < 3 { continue }\n  defer { print \"cleanup\" }\n  break visits\n}\nassert found == 3\n",out="cleanup\n".encode(),status=0),
    case("within-loop","let late: Result[Int] = within 20ms { while true { time.sleep(1s) } }\nassert late is Err(_)\n",out="".encode(),status=0),
    case("worker-scope","let values = [1, 2, 3, 4] |> par-map(jobs: 2) { |i|\n  var total = 0\n  for j in range(3) { total += i + j }\n  total\n} |> collect()\nassert values == [6, 9, 12, 15]\n",out="".encode(),status=0),
    case("stream-scope","stream counted(limit: Int) [io] -> Stream[Int] {\n  defer { print \"closed\" }\n  for i in range(limit) { yield i }\n}\nvar total = 0\nfor i in counted(5) { total += i; if i == 2 { break } }\nassert total == 3\n",out="closed\n".encode(),status=0),
    case("label-context","var total = 0\nctx \"phase\" {\n  for i in range(3) { total += i }\n}\nassert total == 3\n",out="".encode(),status=0),
    case("tempdir-context","var total = 0\ntempdir dir {\n  for i in range(3) { total += i }\n  assert dir.exists()?\n}\nassert total == 3\n",out="".encode(),status=0),
    case("term-loop","for i in range(8) {\n  if i == 3 { process.kill(process.current_pid()?, signal: \"TERM\")? }\n  print ${i}\n}\nprint \"no\"\n",out="0\n1\n2\n".encode(),status=3),
    case("term-hook-loop","on TERM [io] { print \"caught\"; exit 0 }\nfor i in range(8) {\n  if i == 3 { process.kill(process.current_pid()?, signal: \"TERM\")? }\n  print ${i}\n}\nprint \"no\"\n",out="0\n1\n2\ncaught\n".encode(),status=0),
    case("owned-root","var total = 0\nfor i in range(3) {\n  let root = fs.open_root(p\".\")?\n  for j in range(2) { total += i + j }\n  root.close()?\n}\nassert total == 9\n",out="".encode(),status=0),
    case("environment-context","var total = 0\nenv ({BPOZ305_SCOPE: \"inside\"}) {\n  for i in range(3) { total += i }\n}\nassert total == 3\n",out="".encode(),status=0),
))
IR_EXPECT={name:0 for name in ('length-only','global-byte-at-only','str-length-only','local-existing-slot','optional-unwrap','byte-at-64','byte-iter-64','range-sum-64','nested-value','break-value-loop','root-cleanup','worker-scope','stream-scope')}
for n in (64,4096,262144):
    data=b"a"*(n//2-1)+"é".encode()+b"b"*(n//2-2)+b"\n"
    assert len(data)==n
    controls.extend((
        case(f"byte-at-{n}",f"let data = io.stdin_bytes()?\nvar at = 0\nvar total = 0\nwhile at < data.len() {{\n  total += data.byte_at(at) ?? 0\n  at += 1\n}}\nassert total == {sum(data)}\n",data),
        case(f"byte-iter-{n}",f"let data = io.stdin_bytes()?\nvar total = 0\nfor byte in data {{ total += byte }}\nassert total == {sum(data)}\n",data),
        case(f"range-sum-{n}",f"var total = 0\nfor i in range({n}) {{ total += i }}\nassert total == {n*(n-1)//2}\n"),
    ))
def sample(c,arm,label,timed,strict=True,profile=False):
    name,script,data,out,status,diag=c;home=ROOT/label;home.mkdir()
    temp=home/"tmp";temp.mkdir()
    env={"PATH":"/usr/bin:/bin","HOME":str(home),"TMPDIR":str(temp),"XDG_CACHE_HOME":str(home/"cache"),"LC_ALL":"C.UTF-8","TZ":"UTC","XSH_PREPARED_CACHE":"off"}
    if profile: env["ZXSH_PREP_PROFILE_FILE"]=str(home/"profile.json")
    # Same actual executable pathname, same filesystem. Hardlink setup is outside timing.
    EXEC.unlink(missing_ok=True)
    os.link(PRODS/arm/"bin"/"zxsh", EXEC)
    with tempfile.TemporaryFile() as fin,tempfile.TemporaryFile() as fout,tempfile.TemporaryFile() as ferr:
        fin.write(data);fin.seek(0)
        tick=time.perf_counter_ns() if timed else 0
        proc=subprocess.Popen([str(EXEC),str(script)],cwd=home,env=env,stdin=fin,stdout=fout,stderr=ferr,start_new_session=True)
        try:
            fd=os.pidfd_open(proc.pid)
            try:
                if not select.select([fd],[],[],30)[0]:raise TimeoutError(name)
            finally:os.close(fd)
            _,rc,usage=os.wait4(proc.pid,0);proc.returncode=os.waitstatus_to_exitcode(rc)
        finally:
            if proc.returncode is None:os.killpg(proc.pid,signal.SIGKILL);proc.wait()
        wall=time.perf_counter_ns()-tick if timed else 0
        fout.seek(0);ferr.seek(0);stdout=fout.read(1<<20);stderr=ferr.read(1<<20)
        assert not fout.read(1) and not ferr.read(1)
    (home/"stdout").write_bytes(stdout);(home/"stderr").write_bytes(stderr)
    row={"case":name,"arm":arm,"status":proc.returncode,"source_sha256":sha(script.read_bytes()),"stdin_sha256":sha(data),"stdout_sha256":sha(stdout),"stderr_sha256":sha(stderr)}
    if profile:
        try:
            d=json.loads((home/"profile.json").read_text())
            assert d["cache_status"]=="disabled" and d["verify_cpu_ns"]>0
            row.update(ir_insts=d["ir_insts"],funcs=d["funcs"])
        except (OSError,ValueError,AssertionError,KeyError):
            row["ir_profile_missing"]=True
    if timed:row.update(cpu_ns=round((usage.ru_utime+usage.ru_stime)*1e9),wall_ns=wall)
    expected_match=(proc.returncode in (2,3) if status is None else proc.returncode==status) and stdout==out
    expected_match=expected_match and (diag is None or diag in stderr) and (status!=0 or not stderr)
    row["expected_match"]=expected_match
    save(home/"receipt.json",row)
    if strict:assert expected_match,(name,arm,proc.returncode,stdout[:120],stderr[:250])
    return row
def wire(row):return row["status"],row["stdout_sha256"],row["stderr_sha256"]
proof={}
for c in controls:
    profile=c[0] in IR_EXPECT
    a,b=[sample(c,arm,f"control-{c[0]}-{arm}",False,False,profile) for arm in ("baseline","opt")]
    proof[c[0]]={"baseline_expected":a["expected_match"],"opt_expected":b["expected_match"],"wire_equal":wire(a)==wire(b)}
    if profile:
        valid="ir_insts" in a and "ir_insts" in b and a["funcs"]==b["funcs"] and b["ir_insts"]-a["ir_insts"]==IR_EXPECT[c[0]]
        proof[c[0]]["emitted_ir_expected"]=valid
# Real traced entry evaluation under the same literal executable and script path.
TRACE=ROOT/"trace.xsh";TRACE.write_text("var n = 0\nfor i in range(3) {\n  let counted = [1, 2] |> count()\n  n += i + counted\n}\nprint ${n}\n")
TOOLS=EXEC.parent
def tools_for(arm):
    for name in ("zxsh","zxsht","xsh-test-helper"):
        path=TOOLS/name;path.unlink(missing_ok=True);os.link(PRODS/arm/"bin"/name,path)
def tool_env(home):
    return {"PATH":"/usr/bin:/bin","HOME":str(home),"TMPDIR":str(home/"tmp"),"XDG_CACHE_HOME":str(home/"cache"),"LC_ALL":"C.UTF-8","TZ":"UTC","XSH_PREPARED_CACHE":"off"}
TRACE_CWD=ROOT/"trace-work";TRACE_CWD.mkdir();(TRACE_CWD/"tmp").mkdir()
trace_rows={}
for arm in ("baseline","opt"):
    tools_for(arm)
    run=subprocess.run([str(TOOLS/"zxsht"),"trace","--raw","--trace-format","jsonl",str(TRACE)],cwd=TRACE_CWD,env=tool_env(TRACE_CWD),capture_output=True,timeout=30)
    raw=ROOT/f"trace-{arm}.jsonl";raw.write_bytes(run.stderr);(ROOT/f"trace-{arm}.stdout").write_bytes(run.stdout)
    events=[]
    try:
        for line in raw.read_bytes().splitlines():
            event=json.loads(line)
            assert "start_time_us" in event and "duration_us" in event
            # These two elapsed/timestamp fields only; preserve every other field.
            event["start_time_us"]=None
            if event["duration_us"] is not None:event["duration_us"]=0
            events.append(event)
    except (AssertionError,ValueError):events=[]
    kinds=[e.get("kind") for e in events]
    trace_rows[arm]={"status":run.returncode,"stdout":run.stdout.decode(errors="replace"),"events":events,"expected":run.returncode==0 and run.stdout==b"9\n" and kinds==["script.enter","stream.stage.enter","stream.stage.exit","stream.stage.enter","stream.stage.exit","stream.stage.enter","stream.stage.exit","core.call","core.result","script.exit"]}
proof["trace"]={"wire_equal":trace_rows["baseline"]==trace_rows["opt"],"baseline_expected":trace_rows["baseline"]["expected"],"opt_expected":trace_rows["opt"]["expected"]}
save(ROOT/"trace-contract.json",trace_rows)
# Coverage discovery uses isolated roots, identical cwd in each arm. Preserve
# both the admitted scalar test and the known fail-closed unsupported loop/list.
for case_name,source,status in (("coverage-admitted","test observed {\n  let n = 3\n  assert n == 3\n}\n",0),("coverage-refusal","test observed { let xs = [3, 1, 2]\nassert xs.len() == 3\n}\n",2)):
    covroot=ROOT/case_name;covroot.mkdir();(covroot/"tmp").mkdir()
    (covroot/"coverage.xsh").write_text(source)
    actual=covroot/"coverage.json";covrows={}
    for arm in ("baseline","opt"):
        tools_for(arm);actual.unlink(missing_ok=True)
        run=subprocess.run([str(TOOLS/"zxsht"),"test","--jobs","1","--cov-json",str(actual),"coverage.xsh"],cwd=covroot,env=tool_env(covroot),capture_output=True,timeout=30)
        (covroot/f"{arm}.stdout").write_bytes(run.stdout);(covroot/f"{arm}.stderr").write_bytes(run.stderr)
        exists=actual.is_file()
        content=actual.read_bytes() if exists else b""
        (ROOT/f"{case_name}-{arm}.json").write_bytes(content)
        if status==0:
            valid=run.returncode==0 and run.stdout==b"coverage.xsh::observed ... ok\ntest result: ok. 1 passed; 0 failed; 0 skipped\n" and not run.stderr and exists
            if valid:
                data=json.loads(content)
                valid=any(a.get("file")=="coverage.xsh" and a.get("covered_lines")==2 for a in data["source_coverage"])
        else:
            valid=run.returncode==2 and not run.stdout and run.stderr==b"err[zxsh.unsupported]: coverage requires source statements with unambiguous checkpoints and no unmeasured branches or modules\n" and not exists
        covrows[arm]={"expected":valid,"status":run.returncode,"stdout_sha256":sha(run.stdout),"stderr_sha256":sha(run.stderr),"coverage_sha256":sha(content),"coverage_exists":exists}
    proof[case_name]={"wire_equal":covrows["baseline"]==covrows["opt"],"baseline_expected":covrows["baseline"]["expected"],"opt_expected":covrows["opt"]["expected"]}
    save(ROOT/f"{case_name}-contract.json",covrows)

passed=all(all(v.values()) for v in proof.values())
save(ROOT/"correctness.json",{"controls":len(proof),"script_controls":len(controls),"arms":2,"all_match":passed,"cases":proof})
print(json.dumps(proof,sort_keys=True))
if not passed:
    print("HOLD_CONTROL: no timing performed");sys.exit(2)
print(f"{len(proof)} exact control pairs passed")
# One native job, no concurrent benchmark processes. Refuse a busy VM before measurement.
cpus=sorted(os.sched_getaffinity(0));cpu=cpus[-1];os.sched_setaffinity(0,{cpu})
def cpu_stat():
    fields=next(x.split()[1:] for x in pathlib.Path("/proc/stat").read_text().splitlines() if x.startswith(f"cpu{cpu} "))
    return tuple(int(x) for x in fields[:8])
a=cpu_stat();time.sleep(3);b=cpu_stat();d=[y-x for x,y in zip(a,b)]
idle=(d[3]+d[4])/sum(d) if sum(d) else 0
save(ROOT/"timing-admission.json",{"cpu":cpu,"affinity_before":cpus,"idle_fraction":idle,"cpu_stat_delta":d,"loadavg":os.getloadavg(),"independent_dedicated_host":False})
if idle<0.9 or d[7]!=0:
    print("HOLD_CONTENDED_HOST: no timing performed");sys.exit(2)
rng=random.Random(30520261230);rows=[];results={}
for label in ("byte-at","byte-iter","range-sum"):
    c=next(c for c in controls if c[0]==label+"-262144")
    orders=[("baseline","opt")]*2+[("opt","baseline")]*2+[("baseline","baseline")]*4+[("opt","opt")]*4
    rng.shuffle(orders);paired=[];aa=[];bb=[];noise=[];wall_mixed=[];wall_same=[]
    for i,order in enumerate(orders):
        pre=cpu_stat()
        a,b=[sample(c,arm,f"measure-{label}-{i}-{slot}",True) for slot,arm in enumerate(order)]
        post=cpu_stat()
        assert wire(a)==wire(b)
        a["pair"]=i;b["pair"]=i;rows.extend((a,b))
        x,y=a["cpu_ns"],b["cpu_ns"];assert x>0 and y>0
        ratio=max(x,y)/min(x,y)
        if order[0]==order[1]:(aa if order[0]=="baseline" else bb).append(ratio)
        else:paired.append(y/x if order[0]=="baseline" else x/y)
        wx,wy=a["wall_ns"],b["wall_ns"];assert wx>0 and wy>0
        if order[0]==order[1]:wall_same.append(max(wx,wy)/min(wx,wy))
        else:wall_mixed.append(wy/wx if order[0]=="baseline" else wx/wy)
        if post[7]!=pre[7]:noise.append(i)
    ceiling=max(aa+bb);admitted=ceiling<=1.05 and not noise
    results[label]={"candidate_over_baseline":paired,"median_ratio":statistics.median(paired),
        "same_baseline_noise_ratios":aa,"same_opt_noise_ratios":bb,"max_same_arm_noise":ceiling,"steal_pairs":noise,
        "candidate_over_baseline_wall":wall_mixed,"wall_median_ratio":statistics.median(wall_mixed),"wall_max_same_arm_noise":max(wall_same),"admitted":admitted,"all_pairs_improvement_beyond_noise":admitted and max(paired)<1/ceiling}
save(ROOT/"timing.json",{"seed":30520261230,"profile":"native uninstrumented x86-64 ReleaseSafe","observations":rows,"cases":results,"scope":"exploratory one hosted native runner, not production qualification"})
print(json.dumps(results,sort_keys=True))
if not all(r["admitted"] for r in results.values()):
    print("HOLD_NOISE: no qualified performance claim");sys.exit(2)
