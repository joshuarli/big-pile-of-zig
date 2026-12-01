type Box[T] = {values: List[T] = []}
type Numbers = Box[Int]
const settings = {tags: [3, 4]}
cli main(tags = settings.tags) [io] {
  defer { print "finished" }
  let box = Numbers(values: tags)
  print ${[f"{n}" for n in box.values].join(",")}
}
