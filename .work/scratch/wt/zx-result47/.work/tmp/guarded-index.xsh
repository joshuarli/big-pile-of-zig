pure rows() -> Result[List[Str]?] { Ok(["item"]) }
pure first() -> Result[Str] { Ok(rows()?[0]) }
