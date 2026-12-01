proc metadata() -> Str { print "SIDE EFFECT"; "x" }
cli main() with metadata() {}
