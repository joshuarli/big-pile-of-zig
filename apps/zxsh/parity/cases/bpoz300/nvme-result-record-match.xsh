type TransportReply = {result: UInt, data: Bytes}
type Reply = {result: Int, data: Bytes}

pure transport() -> TransportReply {
  {result: 1, data: b""}
}

pure outcome() -> Result[TransportReply, Str] {
  Ok({result: 1, data: b""})
}

pure signed_outcome() -> Result[Reply, Str] {
  Ok({result: 1, data: b""})
}

pure signed_reply() -> Reply {
  {result: 1, data: b""}
}

pure reply() -> Reply {
  let outcome = outcome()
  match outcome {
    Err(_) => {
      {result: 0, data: b""}
    }
    Ok(reply) => {
      {result: reply.result, data: reply.data}
    }
  }
}

pure reply_variable() -> Reply {
  let outcome = outcome()
  match outcome {
    Err(_) => {
      {result: 0, data: b""}
    }
    Ok(reply) => {
      reply
    }
  }
}

pure reordered() -> Reply {
  let outcome = outcome()
  match outcome {
    Ok(reply) => {
      {result: reply.result, data: reply.data}
    }
    Err(_) => {
      {result: 0, data: b""}
    }
  }
}

pure unannotated() -> Int {
  let outcome = outcome()
  let out = match outcome {
    Err(_) => {
      {result: 0, data: b""}
    }
    Ok(reply) => {
      {result: reply.result, data: reply.data}
    }
  }
  out.result
}

pure scalar_match() -> Int {
  let reply = transport()
  let out = match true {
    false => {
      {result: 0, data: b""}
    }
    true => {
      {result: reply.result, data: reply.data}
    }
  }
  out.result
}

pure conditional(flag: Bool) -> Int {
  let out = if flag {
    transport()
  } else {
    signed_reply()
  }
  out.result
}

pure unsigned() -> TransportReply {
  let outcome = signed_outcome()
  match outcome {
    Err(_) => {
      {result: 0, data: b""}
    }
    Ok(reply) => {
      {result: reply.result, data: reply.data}
    }
  }
}

pure explicit_result() -> Result[Reply] {
  let outcome = outcome()
  match outcome {
    Err(_) => {
      {result: 0, data: b""}
    }
    Ok(reply) => {
      reply
    }
  }
}

proc result_reply(reply: TransportReply) [error] -> Result[Reply] {
  reply
}

proc result_unsigned(reply: Reply) [error] -> Result[TransportReply] {
  reply
}

proc result_reply_return(reply: TransportReply) [error] -> Result[Reply] {
  return reply
}

print $reply().result
print $reply_variable().result
print $reordered().result
print $unannotated()
print $scalar_match()
print $conditional(false)
print $unsigned().result
let result_reply_out = result_reply({result: 1, data: b""})?
print $result_reply_out.result
let result_unsigned_out = result_unsigned({result: 1, data: b""})?
print $result_unsigned_out.result
let result_reply_return_out = result_reply_return({result: 1, data: b""})?
print $result_reply_return_out.result
match explicit_result() {
  Err(_) => { print "err" }
  Ok(reply) => { print $reply.result }
}
