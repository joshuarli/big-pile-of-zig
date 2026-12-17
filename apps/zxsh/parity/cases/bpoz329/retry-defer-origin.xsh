error E = Fatal(message: Str)
proc cleanup() -> Result[Unit, E] { Err(E.Fatal(message: "cleanup")) }
proc work() [time] -> Result[Str, E] {
  retry [] on (E.Fatal) {
    defer cleanup()?
    "ok"
  }
}
let value = work()?
print $value
