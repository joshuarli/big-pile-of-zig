# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/lexical-effect-bounds.xsh:19-29: a producer yields an infallible host module call, and its inferred effect follows the producer into a without region.
stream delayed_clock() -> Stream[Int] { yield time.now() }
let stamps = delayed_clock() |> collect()
print stamps.len()
print (stamps[0] > 0)
