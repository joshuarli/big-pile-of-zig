var run = 0
proc tick(label: Str) [io] -> Duration { print \$label; 0ms }
let result = retry [tick("first"), tick("second")] { run += 1; 42 }
print (result ?? 0)
print \$run
