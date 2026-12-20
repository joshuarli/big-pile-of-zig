proc get() -> Result[Map[Int, Str], Error] { fail "none" }
let job = get()
env (job) { print hi }
