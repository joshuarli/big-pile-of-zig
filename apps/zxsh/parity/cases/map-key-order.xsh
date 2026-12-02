let bools: Map[Bool, Int] = {[true]: 1, [false]: 2}
let times: Map[Duration, Int] = {[30ms]: 1, [1ms]: 2, [10ms]: 3}
let raw: Map[Bytes, Int] = {[b"z"]: 1, [b"a"]: 2}
let paths: Map[Path, Int] = {[p"/z"]: 1, [p"/a"]: 2}
assert bools.keys() == [false, true]
assert times.keys() == [1ms, 10ms, 30ms]
assert raw.keys() == [b"a", b"z"]
assert paths.keys() == [p"/a", p"/z"]
