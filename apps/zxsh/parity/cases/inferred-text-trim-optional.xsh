type Row = {label: Str?}
pure checked(row) { let _ = row.label.trim(); row.label ?? "default" }
let row: Row = {label: "present"}
let _ = checked(row)
