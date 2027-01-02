proc main(name: Str = "none") { print $name }
let start = main
let names = ["a"]
start.call(@names)?
