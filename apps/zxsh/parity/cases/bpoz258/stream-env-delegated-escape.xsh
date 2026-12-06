# Origin: BPOZ-258, XSH 2c92eebef src/runtime/eval/stream.rs:217-232 and tests/xsh/resource-ownership.xsh:237-252: a resource-bearing failure delegated through an env scope in a producer cannot escape that context, even inside a try block.
error ChildError = Owned(child: ProcessHandle)
stream child() [process, error] -> Stream[Int] {
  let child = spawn run sleep 30 ?
  Err(ChildError.Owned(child: child))?
}
stream parent() [env, process, error] -> Stream[Int] {
  env ({XSH_RESOURCE_SCOPE: "inner"}) { yield @child() }?
}
let captured = try { parent() |> collect() }
print (captured is Err(_))
