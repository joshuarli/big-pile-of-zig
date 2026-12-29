#!/usr/bin/env python3
import ast, base64, hashlib, json, os, subprocess, sys
from pathlib import Path
source, reference, out = map(Path, sys.argv[1:])
path="docs/snippets/tour/25-retry-curl.xsh"
tree=ast.parse((source/"scripts/zxsh-parity.py").read_text())
node=next(n for n in tree.body if isinstance(n,ast.Assign) and any(isinstance(t,ast.Name) and t.id=="SWEEP_FIXED_ENV" for t in n.targets))
fixed=ast.literal_eval(node.value)
assert set(fixed)=={path}
assert fixed[path]=={"https_proxy":"http://[","HTTPS_PROXY":"http://[","ALL_PROXY":"http://[","NO_PROXY":""}
# Scope and strictness: the sweep passes this map to Case, not to a normalizer.
sweep=next(n for n in tree.body if isinstance(n,ast.FunctionDef) and n.name=="sweep")
assert any(isinstance(n,ast.Call) and isinstance(n.func,ast.Name) and n.func.id=="Case" and any(k.arg=="env" and ast.unparse(k.value)=="SWEEP_FIXED_ENV.get(path, {})" for k in n.keywords) for n in ast.walk(sweep))
data=(reference/path).read_bytes()
print("unchanged fixture sha256",hashlib.sha256(data).hexdigest())
paths={"rust":Path("/proof/rust/xsh"),"zig":Path("/proof/zig/zxsh")}
rows=[]
for pair in range(3):
    for arm in (["rust","zig"] if pair%2==0 else ["zig","rust"]):
        work=out/f"{pair}-{arm}"
        work.mkdir()
        (work/"tmp").mkdir()
        script=work/Path(path).name
        script.write_bytes(data)
        env={"XSH_PREPARED_CACHE":"off",**fixed[path],"PATH":"/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin","HOME":str(work),"TMPDIR":str(work/"tmp"),"LANG":"C.UTF-8","LC_ALL":"C.UTF-8"}
        if pair==0 and arm=="rust":
            cv=subprocess.run(["curl","--version"],env=env,capture_output=True,check=True)
            probe=subprocess.run(["curl","-fsS","https://mirror.example.org/releases/index.json"],env=env,capture_output=True,timeout=10)
            assert probe.returncode==5 and b"proxy" in probe.stderr.lower()
            (out/"curl-preflight.json").write_text(json.dumps({"version":cv.stdout.decode(),"status":probe.returncode,"stderr_base64":base64.b64encode(probe.stderr).decode()},indent=2)+"\n")
        result=subprocess.run([str(paths[arm]),script.name],cwd=work,env=env,capture_output=True,timeout=45)
        def normalize(data):
            for needle,replacement in ((str(paths[arm]).encode(),b"<xsh-bin>"),(str(work).encode(),b"<cwd>")):
                data=data.replace(needle,replacement)
            return data
        row={"pair":pair,"arm":arm,"status":result.returncode,"stdout_base64":base64.b64encode(result.stdout).decode(),"stderr_base64":base64.b64encode(result.stderr).decode(),"normalized_stdout":base64.b64encode(normalize(result.stdout)).decode(),"normalized_stderr":base64.b64encode(normalize(result.stderr)).decode()}
        rows.append(row)
        (out/"raw.json").write_text(json.dumps(rows,indent=2)+"\n")
        print(pair,arm,result.returncode,result.stdout.decode(errors="replace"),result.stderr.decode(errors="replace"))
for pair in range(3):
    a,b=[r for r in rows if r["pair"]==pair]
    assert a["status"]==b["status"]==0
    assert a["normalized_stdout"]==b["normalized_stdout"] and a["normalized_stderr"]==b["normalized_stderr"]
    stdout=base64.b64decode(a["stdout_base64"])
    stderr=base64.b64decode(a["stderr_base64"])
    assert b"mirror unavailable:" in stdout
    assert (stdout+stderr).count(b"Unsupported proxy syntax")==4, (stdout,stderr)
(out/"summary.json").write_text(json.dumps({"pairs":3,"exact_matches":3,"retry_curl_diagnostics_per_arm":4,"fixture":path,"runtime_hashes":{a:hashlib.sha256(b.read_bytes()).hexdigest() for a,b in paths.items()}},indent=2)+"\n")
