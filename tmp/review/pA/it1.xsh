let m: Map[Int, Str] = {[3]: "c", [-1]: "a", [2]: "b"}
for {key, value} in m { print $key $value }
for entry in m { print ${entry.key} ${entry.value} }
print ${[e.value for e in m].len()}
