enum Operation { Stop, Start(Int) }
type Walk = {plan: Int?, pending: List[Operation]}

pure reset(walk: Walk) -> Walk {
  let next = {...walk, plan: null, pending: []}
  next
}

let cleared = reset({plan: 2, pending: [Stop]})
assert cleared.plan == null
assert cleared.pending.is_empty()
