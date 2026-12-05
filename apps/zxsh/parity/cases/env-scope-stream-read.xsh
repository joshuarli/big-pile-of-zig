stream values() [env, error] -> Stream[Str] {
  yield env.get("SCOPE_STREAM")?
  yield env.get_or("SCOPE_STREAM", "missing")?
}

proc gather(value: Str) [env, error] -> Result[List[Str]] {
  env ({SCOPE_STREAM: value}) { values() |> collect() }?
}

print ${gather("first")?.join(",")}
print ${gather("second")?.join(",")}
print ${env.get_or("SCOPE_STREAM", "unset")?}
