let deps: List[Str] = ["musl", "zlib"]
var argv: List[Str] = ["cc", "-O2"]
let paths: List[Path] = [p"src/main.c", p"lib/foo.c"]
var count: Int = 0
print $deps.len() $argv.len() $paths.len() $count
