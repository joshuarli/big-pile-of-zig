type Row = {value: Int, detail: Str?}
let with_detail: List[Row] = [{value: 65536, detail: "found"}]
let without_detail: List[Row] = [{value: 32767, detail: null}]
let present = with_detail
  |> first()?.value == 65536
let detail = with_detail
  |> first()?.detail ?? "missing"
let absent = without_detail
  |> first()?.detail ?? "missing"
print ${present}
print ${detail}
print ${absent}
