let features = unix.cpu_features()
print ${features.join(" ")}
print ${features.len()}
proc listed() [process] -> List[Str] { return unix.cpu_features() }
for feature in listed() { print $feature }
