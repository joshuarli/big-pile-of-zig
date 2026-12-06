let argv: List[Union[Str, Path]] = ["printf", "%s|", p"/tmp", "word"]
let output = run.text @argv
print $output
let counts: List[UInt] = [1, 2]
let numbers = run.text echo @counts
print $numbers
let mixed: List[Union[Int, Bool, Duration]] = [1, true, 2s]
let shown = run.text echo @mixed
print $shown
