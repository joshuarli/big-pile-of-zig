let ordered = [{value: 3}, {value: 1}]
assert ordered |> min()? == {value: 1}
assert ordered |> max()? == {value: 3}
let shaped = [{z: 1, a: {depth: 9}}, {a: {depth: 3}, z: 9}]
assert shaped |> min()? == {a: {depth: 3}, z: 9}
assert shaped |> max()? == {z: 1, a: {depth: 9}}
