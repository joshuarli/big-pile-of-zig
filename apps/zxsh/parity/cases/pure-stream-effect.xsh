stream numbers(items: List[Int]) { for item in items { yield item } }
pure relay(items: List[Int]) { numbers(items) }
