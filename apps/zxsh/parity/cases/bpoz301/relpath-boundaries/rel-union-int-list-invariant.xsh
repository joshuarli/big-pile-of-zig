pure size(v:Union[Str,List[UInt]]) -> Int { match v { text is Str => text.byte_len(), nums is List[UInt] => nums.len() } }
let nums:List[Int]=[1,2]
print ${size(nums)}
