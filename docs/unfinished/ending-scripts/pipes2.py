import sys; sys.path.insert(0,'/home/user/w/life/kill')
import kill as K,runpy
E=K.EFF; N='sh -c "echo l; exec ./c a"'
K.WORK.clear(); K.WORK.update({
 "d1":(f'defer {{ note("d1") }}\ndefer {{ run ./c a | run ./c b; note("d2") }}\ndefer {{ note("d3") }}',"ab"),
 "d err":(f'proc f() {E} -> Result[Unit] {{ defer {{ note("d1") }}\ndefer {{ run ./c a | run ./c b; note("d2") }}\nrun false; Ok() }}\nlet t = f()',"ab"),
 "d errdefer":(f'proc f() {E} -> Result[Unit] {{ defer {{ note("d1") }}\nerrdefer {{ run ./c a | run ./c b; note("d2") }}\nrun false; Ok() }}\nlet t = f()',"ab"),
 "d text":(f'proc f() {E} {{ defer {{ let t = run.text ./c a | run ./c b ?; note("fd") }} }}\nf()',"ab"),
 "d status":(f'proc f() {E} {{ defer {{ let t = run.status ./c a | run ./c b; note("fd") }} }}\nf()',"ab"),
 "d try":(f'proc f() {E} {{ defer {{ let t = try {{ run ./c a | run ./c b }}; note("fd") }} }}\nf()',"ab"),
 "d within":(f'proc f() {E} {{ defer {{ let t = within 20s {{ run ./c a | run ./c b }}; note("fd") }} }}\nf()',"ab"),
 "d limit":(f'proc f() {E} {{ defer {{ let t = within 700ms {{ run ./c a | run ./c b }}; note("fd") }} }}\nf()',"ab"),
 "d proc":(f'proc h() {E} {{ defer {{ note("hd") }}; run ./c a | run ./c b; note("h") }}\nproc f() {E} {{ defer {{ h() }}; note("f") }}\nf()',"ab"),
 "d loop":(f'proc f() {E} {{ defer {{ for l in run.stream --text {N} {{ run ./c b | run cat }}; note("fd") }} }}\nf()',"ab"),
 "d run loop":(f'proc f() {E} {{ defer {{ for l in run.stream --text {N} {{ run ./c b }}; note("fd") }} }}\nf()',"ab"),
 "j1 defer":('let l = ["a"] |> par-map(jobs: 1) { |n| defer { run ./c $n | run cat; note("jd") }; n } |> collect()',"a"),
 "j2 defer":('let l = ["a", "b"] |> par-map(jobs: 2) { |n| defer { run ./c $n | run cat; note("jd") }; n } |> collect()',"ab"),
 "j2 text":('let l = ["a", "b"] |> par-map(jobs: 2) { |n| run.text ./c $n | run cat ?; n } |> collect()',"ab"),
 "j2 status":('let l = ["a", "b"] |> par-map(jobs: 2) { |n| let s = run.status ./c $n | run cat; n } |> collect()',"ab"),
 "j2 try":('let l = ["a", "b"] |> par-map(jobs: 2) { |n| let t = try { run ./c $n | run cat }; n } |> collect()',"ab"),
 "j1 text":('let l = ["a"] |> par-map(jobs: 1) { |n| run.text ./c $n | run cat ?; n } |> collect()',"a"),
 "d map1":(f'proc f() {E} {{ defer {{ let l = ["a"] |> par-map(jobs: 1) {{ |n| run ./c $n | run cat; n }} |> collect(); note("fd") }} }}\nf()',"a"),
 "d map2":(f'proc f() {E} {{ defer {{ let l = ["a", "b"] |> par-map(jobs: 2) {{ |n| run ./c $n | run cat; n }} |> collect(); note("fd") }} }}\nf()',"ab"),
 "j2 proc":(f'proc f(n: Str) {E} {{ defer {{ note("fd") }}; run ./c $n | run cat; note("never") }}\nlet l = ["a", "b"] |> par-map(jobs: 2) {{ |n| f(n); n }} |> collect()',"ab"),
})
exec(compile(open('/home/user/w/life/kill/kill.py').read().split("if __name__=='__main__':")[1].replace('\n    ','\n').strip('\n'),'main','exec'),{**vars(K),'sys':sys})
