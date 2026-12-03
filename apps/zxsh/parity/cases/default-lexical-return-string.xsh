proc choose(value = if true { defer { print "cleanup" }; return "owned" } else { 4 }) [io] -> Str { "body" }
proc caller() [io] -> Str { let text = choose(); print $text; text }
print ${caller()}
