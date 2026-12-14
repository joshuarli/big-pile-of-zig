const flags = {[true]: 1, [false]: 0}
const data = {[b"z"]: 4, [b"a"]: 5}
const delays = {[20ms]: 3, [1ms]: 2}
const paths: Map[Path, Int] = {[p"z"]: 7}
const unsigned: Map[UInt, Str] = {[3]: "three"}
print (flags[false]) (data[b"a"]) (delays[20ms]) (paths[p"z"]) (unsigned[3])
