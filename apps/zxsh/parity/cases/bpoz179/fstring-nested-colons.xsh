proc measure(counts: Map[Int, Str], bonus: Int = 1) -> Int { counts.len() + bonus }
proc keyed(counts: Map[Str], bonus: Int = 9) -> Int { counts.len() + bonus }
print f"{measure(counts: {[7]: "a" for x in [1, 2, 3]})}"
print f"{measure(...{counts: {[x]: "b" for x in [1, 2, 3]}, bonus: 10})}"
print f"{2 in {[x]: x for x in [1, 2]}}"
print f"{keyed(map.empty(), bonus: 3)}"
print f"[{ {a: 1}.a }]"
let m = {["a:b"]: 1}
print f"{m["a:b"]}"
