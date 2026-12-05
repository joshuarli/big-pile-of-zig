stream values() [process, error] -> Stream[List[Result[Status]]] {
  let child = spawn run /usr/bin/true ?
  yield [wait child, wait child]
}
