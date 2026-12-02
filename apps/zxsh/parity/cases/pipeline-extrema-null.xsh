pure minimum(values) { values |> min() }
assert minimum([null])? == null
assert minimum([8, 4])? == 4
assert [null, null] |> max()? == null
