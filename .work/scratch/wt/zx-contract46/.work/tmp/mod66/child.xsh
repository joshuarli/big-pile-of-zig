##! Portable rows.
type Nested = {ok: Bool, title: Str}
type Row = {id: Int, meta: Nested}
## One item.
export pure item() -> Row { {id: 7, meta: {ok: true, title: "seven"}} }
## Items.
export pure items() -> List[Row] { [item()] }
## A checked row.
export pure checked() -> Result[Row, Error] { Ok(item()) }
## A checked list.
export pure all() -> Result[List[Row], Error] { Ok(items()) }
## Text.
export pure words() -> List[Str] { ["left", "right"] }

