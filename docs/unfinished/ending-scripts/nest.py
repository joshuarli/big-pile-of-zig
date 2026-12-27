import sys; sys.path.insert(0,'/home/user/w/life/kill')
import kill as K
E=K.EFF
N='sh -c "echo l; exec ./c a"'
K.WORK.clear(); K.WORK.update({
 "stream_run":(f'for l in run.stream --text {N} {{ run ./c b }}',"ab"),
 "stream_text":(f'for l in run.stream --text {N} {{ let t = run.text ./c b ? }}',"ab"),
 "spawn_text":('let s = spawn run ./c a ?; let t = run.text ./c b ?',"ab"),
 "within_map1":('let w = within 20s { let l = ["a"] |> par-map(jobs: 1) { |n| run ./c $n; n } |> collect() }',"a"),
 "map2_stream":('let l = ["a", "b"] |> par-map(jobs: 2) { |n| for l in run.stream --text ./c $n { }; n } |> collect()',"ab"),
 "map2_text":('let l = ["a", "b"] |> par-map(jobs: 2) { |n| run.text ./c $n ?; n } |> collect()',"ab"),
 "try_retry":('let t = try { let r = retry [10ms] { run ./c a; note("never") } }',"a"),
 "proc_cleanup":(f'proc g() {E} {{ defer {{ run sh -c r"sleep 0.3; echo g >events" }}; run ./c a }}\ng()',"a"),
 "deferred":(f'proc g() {E} {{ defer {{ run ./c b }} }}\nlet s = spawn run ./c a ?\ng()',"ab"),
 "module":('let m = module.load(p"m.xsh")?.require(L)?\nm.f()?',"a"),
 "background":('run sh -c r"./c a & ./c b"',"ab"),
})
H=K.HOOK
H["cmdslow"]=("",'note("hook"); run ./s h; note("hook ends")')          # the hook's own command cleans up slowly
H["cmdslowagain"]=("",'note("hook"); run ./s h; note("hook ends")')
for x in ("againlate","fail300"): H.pop(x)
if __name__=='__main__':
    sys.argv[0]='kill.py'
    src=open('/home/user/w/life/kill/kill.py').read().split("if __name__=='__main__':")[1]
    g=K.__dict__; import textwrap
    o=K.os.chmod
    def chmod(p,m):
        o(p,m); d=p[:-2]
        open(d+'/s','w').write('#!/bin/sh\n'+K.trap(250)+'echo "$1 begins" >events; sleep 0.6; echo "$1 ends" >events\n'); o(d+'/s',0o755)
        open(d+'/m.xsh','w').write("##! What the script loads.\n## Runs a command.\nexport proc f() [process, error] -> Result[Unit, Error] {\n  run ./c a\n  Ok()\n}\n")
    K.os=type('O',(),{**{n:getattr(K.os,n) for n in dir(K.os) if not n.startswith('__')},'chmod':staticmethod(chmod)})
    s=K.script
    K.script=lambda w,h: s(w,h) if w!='module' else "type L = module {\n  export proc f() [process, error] -> Result[Unit, Error]\n}\n"+s(w,h)
    exec(textwrap.dedent(src),g)
