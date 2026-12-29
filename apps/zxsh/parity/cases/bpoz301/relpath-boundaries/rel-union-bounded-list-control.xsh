type Port=Int range 1..=65535
pure size(v:Union[Str,List[Int]]) -> Int { match v { text is Str => text.byte_len(), nums is List[Int] => nums.len() } }
let ports:List[Port]=[10,20]
let base:List[Int]=ports
print ${size(base)}
