type Name = Result[Str]
pure identity(value: Str) -> Name { Ok(value) }
print ${identity("kept")?}
