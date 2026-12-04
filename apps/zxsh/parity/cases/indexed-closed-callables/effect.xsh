type Callback = proc(value: Int) [io] -> Int
pure invoke(callback: Callback) -> Int {
  let callbacks: List[Callback] = [callback]
  callbacks[0](1)
}
