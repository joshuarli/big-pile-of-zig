type Scale = pure(n: Int) -> Int
type Holder = {name: Str, scale: Scale}

pure double(n: Int) -> Int {
  n * 2
}

proc main(raw: Any, handle: Pure) -> Result[Unit] {
  let a = raw.require(Scale)?
  let b = raw.require(Holder)?
  let c: Holder = raw.require()?
  let d = raw is Scale
  let e: Scale = raw
  let f: Scale = handle
  let g = [1, 2] |> map(a) |> collect
  return
}
