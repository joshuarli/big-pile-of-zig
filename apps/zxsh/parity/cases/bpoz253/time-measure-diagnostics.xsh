proc f() [process] {
  let m = time.measure(process.command_argv("true", ["true"]))
}
let a = time.seconds("3")
let b = time.measure(1)
let c = time.measure()
let d = time.measure(process.command_argv("true", ["true"]), quiet: 1)
let e: Duration = time.seconds(seconds: 2, extra: 1)
