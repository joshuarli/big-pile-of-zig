type ListInput = {x: List[Str]}
type MapInput = {x: Map[Str, Str]}
let values: List[Str?] = ["hi"]
let wrong_list: ListInput = {x: values}
let mapping: Map[Str, Str?] = {["key"]: "hi"}
let wrong_map: MapInput = {x: mapping}
let wrong_map_literal: MapInput = {x: {["key"]: null}}
