let names = ["a b", "c"]
let empty: List[Str] = []
run printf "[%s]\n" @names
run printf "[%s]\n" x @empty y
let paths = [p"/tmp/x", p"rel"]
run printf "<%s>\n" @paths
run printf "<%s>\n" @(["z", "w"])
let ints = [1, -2]
run printf "(%s)\n" @ints
let flags = [true, false]
run printf "(%s)\n" @flags
let waits = [1500ms, 2s]
run printf "(%s)\n" @waits
let stored = true
let level: List[Str] = if stored { ["-0"] } else { [] }
run printf "{%s}\n" -q @level @names
let cmd = ["printf", "%s|", "head"]
run @cmd
print ""
let captured = run.text printf "%s," @names ?
print $captured
cd ("/tmp") {
  run printf "%s\n" @level
}
