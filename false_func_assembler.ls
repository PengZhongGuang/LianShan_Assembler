
module as_decode;//不是真的要导入模块，我想表达的是为函数功能在ls源码中是支持模块引入的。

ls_bit64 *FALSE_FUNC_ASSEMBLER_array(){
    //语法不见的对，我只是想表达这个伪函数返回来一个数组。
  return [
    {
        ......
    }
  ];
}


//这个示例的内容不是真的要表达，我的意图是让伪函数的结构可以是一个完整的JSON结构体。编译器能正确的取出内部设定好的参数或指令。
//注意，是否要把伪函数内的内容编译成二进制取决于功能，如果需要就编译到二进制，如果不需要就只是取伪函数内的设置，类似程序开发中的config的作用。也可用做程序的配置文件或固定数据。
//比如目前我们要实现：“汇编器”，那么就可以在这种伪函数中提前写入指令集、二进制格式、汇编规则等等，编译器在编译时就可以直接使用这些数据，而不需要再从外部读取。
ls_void FALSE_FUNC_ASSEMBLER_helper(){
  "format": "ls-asm-json",
  "version": 1,
  "arch": "x86_64",
  "os": "macos",
  "module": "demo",
  "functions": FALSE_FUNC_ASSEMBLER_array() //结构不一定对，我只是想表达，这个伪函数能调用其他普通函数、伪函数、模块函数等等。取到正确的值。
}

ls_void FALSE_FUNC_ASSEMBLER_qit:(ls_bit64)qit{
  "format": "ls-asm-json",
  "version": qit,//这个示例是表示，这种伪函数会有动态变量。可以根据行参来设置具体JSON的内容。比如这里的version就可以根据行参qit来设置。
  "arch": "x86_64",
  "os": "macos",
  "module": "demo",
  "functions": [
    {
        ......
    }
  ]
}
