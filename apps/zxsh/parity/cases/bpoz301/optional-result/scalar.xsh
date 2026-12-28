
proc scalar(flag: Bool) -> Result[Any]? {
  if flag { Ok(11) } else { null }
}
print ${scalar(false) == null}
