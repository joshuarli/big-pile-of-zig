
proc required() -> Result[List[Any]] { Ok([9]) }
print ${required()?.len()}
