stream child_pids(h: ProcessHandle) -> Stream[Int] { yield h.pid }
proc factory() [process, error] -> Result[Stream[Int]] {
  let h = spawn run /bin/sleep 30 ?
  Ok(child_pids(h))
}
let pids = factory()? |> collect()
print (process.kill(pids[0], signal: "0") is Ok(_))
