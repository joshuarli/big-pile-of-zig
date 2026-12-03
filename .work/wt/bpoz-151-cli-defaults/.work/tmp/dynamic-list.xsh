proc defaults() [io] -> List[Int] { print DEFAULT_EXECUTED; [1, 2] }
cli main(tags = defaults()) [io] { print BODY_EXECUTED; print ${[f"{n}" for n in tags].join(",")} }
