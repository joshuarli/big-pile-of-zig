type Scale = pure(n: Int) -> Int

pure double(n: Int) -> Int {
  n * 2
}

let scale: Scale = double
let scaled = [1, 2] |> map(scale) |> collect
print ${scaled.len()}
