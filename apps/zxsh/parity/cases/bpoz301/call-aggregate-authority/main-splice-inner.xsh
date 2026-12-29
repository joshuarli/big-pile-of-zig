proc main(name: Str = "none") { print $name }
let start = main
let names = ["a"]
proc go() { let inner = main; inner(@names) }
go()
