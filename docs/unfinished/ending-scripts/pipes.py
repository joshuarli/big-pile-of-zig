import sys; sys.path.insert(0,'/home/user/w/life/kill')
import kill as K,runpy
E=K.EFF; N='sh -c "echo l; exec ./c a"'
K.WORK.clear(); K.WORK.update({
 "pipe":('run ./c a | run ./c b',"ab"),
 "pipe first":('run ./c a | run true',"a"),
 "pipe last":('run true | run ./c a',"a"),
 "pipe text":('let t = run.text ./c a | run ./c b ?',"ab"),
 "pipe status":('let t = run.status ./c a | run ./c b',"ab"),
 "pipe status?":('let t = run.status ./c a | run ./c b ?',"ab"),
 "pipe try":('let t = try { run ./c a | run ./c b }',"ab"),
 "pipe proc":(f'proc f() {E} {{ defer {{ note("fd") }}; run ./c a | run ./c b; note("never") }}\nlet t = f()',"ab"),
 "pipe retry":('let t = retry [10ms] { run ./c a | run ./c b; note("never") }',"ab"),
 "pipe within":('let w = within 20s { run ./c a | run ./c b; note("never") }',"ab"),
 "pipe limit":('let w = within 700ms { run ./c a | run ./c b; note("never") }',"ab"),
 "pipe map1":('let l = ["a"] |> par-map(jobs: 1) { |n| run ./c $n | run cat; n } |> collect()',"a"),
 "pipe map2":('let l = ["a", "b"] |> par-map(jobs: 2) { |n| run ./c $n | run cat; n } |> collect()',"ab"),
 "pipe loop":(f'for l in run.stream --text {N} {{ run ./c b | run cat }}',"ab"),
 "text loop":(f'for l in run.stream --text {N} {{ let t = run.text ./c b ? }}',"ab"),
 "run loop":(f'for l in run.stream --text {N} {{ run ./c b }}',"ab"),
 "status loop":(f'for l in run.stream --text {N} {{ let t = run.status ./c b }}',"ab"),
 "spawn loop":(f'for l in run.stream --text {N} {{ let s = spawn run ./c b ?; let w = wait s }}',"ab"),
 "sleep loop":(f'for l in run.stream --text {N} {{ time.sleep(5s) }}',"a"),
 "spawn pipe":('let s = spawn run ./c a ?; run ./c b | run cat',"ab"),
 "pipe file":('run ./c a | run ./c b > out.txt',"ab"),
 "pipe defer":(f'proc f() {E} {{ defer {{ run ./c a | run ./c b; note("fd") }} }}\nf()',"ab"),
})
exec(compile(open('/home/user/w/life/kill/kill.py').read().split("if __name__=='__main__':")[1].replace('\n    ','\n').strip('\n'),'main','exec'),{**vars(K),'sys':sys})
