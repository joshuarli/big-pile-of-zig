type Rate = {value: Int?}
type Frame = {rate: Rate}
pure sample(n: Int) -> Frame { {rate: {value: n}} }
pure reset(frame: Frame) -> List[Frame] {
  let items = [{...frame, rate: {value: null}}, frame]
  items
}
let items = reset(sample(4))
assert items[0].rate.value == null
assert items[1].rate.value == 4
