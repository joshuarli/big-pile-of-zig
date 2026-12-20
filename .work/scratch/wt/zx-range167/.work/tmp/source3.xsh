type Port = Int range 1..=65535
type Low = Int range 1..=1023
type Byte = UInt range 0..256

pure listen(port: Port) -> Port {
  port
}

let number = 80
let size: UInt = 80
let low: Low = 80
let plain: Port = number
let unsigned: Port = size
let other: Port = low
let sum: Port = listen(80) + 1
let numbers: List[Int] = [80]
let ports: List[Port] = numbers
let byte: Byte = listen(80)
print ${listen(number)} $plain $unsigned $other $sum ${ports.len()} $byte
