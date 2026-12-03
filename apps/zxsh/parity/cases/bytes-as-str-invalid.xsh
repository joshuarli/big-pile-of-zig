pure invalid(value: Str) -> Result[Str] { value as Str }
pure invalid_int(value: Int) -> Result[Str] { value as Str }
pure invalid_optional(value: Bytes?) -> Result[Str] { value as Str }
