type Options = {output: Str?, tries: Int}
pure box(value) -> Options { let options: Options = {output: value, tries: 1}; options }
print "before"
let _ = box(7)
