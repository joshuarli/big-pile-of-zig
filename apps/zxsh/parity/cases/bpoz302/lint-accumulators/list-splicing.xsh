# café
let flags = ["-g"]
let names = ["main.xsh"]
let argv = ["cc"].extend(flags).extend(["-o", "app"]).extend(names)
print argv.len()
