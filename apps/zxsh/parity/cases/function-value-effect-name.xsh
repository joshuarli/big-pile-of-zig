proc read_value(value = env.get_or("XSH_F2_CALLBACK_VALUE", "fallback")?) [env, error] -> Result[Str] {
  Ok(value)
}
proc retain(callback) {
  callback
}
proc denied() [error] -> Result[Str] {
  let callback = retain(read_value)?
  callback()
}
