# AT&T 语法 ↔ 连山语法 对照表

> ## ⚠️ v0.2 定位调整（必读）
>
> **本表已从「LSA 的输入规范」降级为「编码对拍参照」。**
>
> 现行架构（见《汇编器开发文档.md》v0.3）：
> **不再用 AT&T 文本做中间层，改用连山伪函数直接写汇编。** AT&T 只保留为——
> - **编码基准**：每条连山伪函数该编出什么字节，用旧 AT&T 产物的 clang -c 结果对拍；
> - **语义参照**：`mov:a:X,b:Y` 对应哪条 AT&T、哪组机器码。
>
> 所以本表的正确用法是：**看「连山语法/关键字」列 → 得到连山写法；看「AT&T」列 → 得知对拍基准**。

> 用途：连山伪函数 ↔ AT&T ↔ 机器编码 三方对照。
> 「连山语法/关键字」列 = **现行写法（本源）**；AT&T 列 = **对拍基准**。
> 全部样例来自 `main_ls_bin4` 真实产物（parser.ls 59243 行等）实拍，非推测。

---

## 一、寄存器对照（AT&T → 连山表示）

AT&T 用 `%` 前缀；连山内部用「寄存器编号 + 宽度」表示。

| AT&T | 编号(0-15) | 宽度 | 用途 | 连��常量建议 | 连山语法/关键字怎么用 |
|---|---|---|---|---|---|
| `%rax` | 0 | 64 | 累加器/返回值 | `REG_RAX = 0` | `open const ls_bit64 REG_RAX = 0;` |
| `%rcx` | 1 | 64 | 计数 | `REG_RCX = 1` | `open const ls_bit64 REG_RCX = 1;` |
| `%rdx` | 2 | 64 | 第 3 参 | `REG_RDX = 2` | `open const ls_bit64 REG_RDX = 2;` |
| `%rbx` | 3 | 64 | callee-saved | `REG_RBX = 3` | `open const ls_bit64 REG_RBX = 3;` |
| `%rsp` | 4 | 64 | 栈指针 | `REG_RSP = 4` | `open const ls_bit64 REG_RSP = 4;` |
| `%rbp` | 5 | 64 | 帧指针 | `REG_RBP = 5` | `open const ls_bit64 REG_RBP = 5;` |
| `%rsi` | 6 | 64 | 第 2 参 | `REG_RSI = 6` | `open const ls_bit64 REG_RSI = 6;` |
| `%rdi` | 7 | 64 | 第 1 参 | `REG_RDI = 7` | `open const ls_bit64 REG_RDI = 7;` |
| `%r8`~`%r9` | 8~9 | 64 | 第 5/6 参（需 REX.B） | `REG_R8 = 8` | `open const ls_bit64 REG_R8 = 8;` |
| `%cl` | 1（低 8 位） | 8 | setcc 目标 | `REG_CL`（=rcx 低字节） | `open const ls_bit64 REG_CL = 1;`（编号同 rcx，靠宽度区分） |
| `%rip` | — | 64 | RIP 相对寻址 | 特殊标记 `MEM_RIP` | `open const ls_bit64 MEM_RIP = 99;`（保留编号） |
| `%xmm0`~`%xmm1` | 0~1 | 128 | SSE 浮点 | `REG_XMM0/1` | `open const ls_bit64 REG_XMM0 = 0;`（SSE 编码域） |

**连山实现**：寄存器名是字符串，用「名字→编号/宽度」映射表。
```ls
// 关键字用法：open 定义函数 / or 链做字符串精确匹配 / str_eq 比较 / return 返回
open ls_bit64 reg_num:(ls_bit64)src,s:(ls_bit64)n{
    or (str_eq:src,n:"rax",3) { return 0; }
    or (str_eq:src,n:"rcx",3) { return 1; }
    or (str_eq:src,n:"rdx",3) { return 2; }
    or (1) { return 255 /* -1，见坑表判负 */; };
}
```
> 用到：`open`（公开函数）· `or…of`（多分支互斥链）· `str_eq`（精确串比）· `return`（返回）。

---

## 二、操作数形态对照

| AT&T 形态 | 样例 | 连山操作数类型 | 连山语法/关键字怎么用 |
|---|---|---|---|
| 寄存器 | `%rax` | `OP_REG` | `open const ls_bit64 OP_REG = 1;` + 去 `%` 查表 |
| 立即数 | `$5` `$100` | `OP_IMM` | `open const ls_bit64 OP_IMM = 2;` + `str_to_int:src` 转数 |
| 立即数（负） | `$-8` | `OP_IMM`（负数） | 用 `ls_bit64_symbol` 变量存值，判 `c=='−'` |
| 大立即数 | `$4609434218613702656` | `OP_IMM`（64 位） | `movabs` 分支；常量写十六进制 |
| 内存 disp(base) | `-8(%rbp)` | `OP_MEM`（disp+base） | `open const ls_bit64 OP_MEM = 3;` + `loop` 扫字符 |
| 内存 (base) | `(%rax)` | `OP_MEM`（仅 base） | 同上，括号内唯一 `%reg` |
| 内存 SIB | `(%rcx,%rax,8)` | `OP_MEM`（base,index,scale） | 括号内按 `,` 三段分别记；`ls_plat_store64` 存到结构 |
| 内存 RIP 相对 | `.Lstr_0(%rip)` `sym(%rip)` | `OP_MEM`（RIP+sym） | 括号内 `%rip` 判定 → 符号字段记名 |
| 符号 | `_helper` `.L_f_1` | `OP_SYM` | `open const ls_bit64 OP_SYM = 4;` + 查符号表 |
| 间接跳转 | `jmp *%rax` | `OP_REG` + `indirect=1` | 记 `indirect` 标志位（`open const ls_bit64 OP_INDIRECT = 16;`） |

**连山实现**：主状态机逐字符扫描，用 `loop` + `or…of` 分派：
```ls
// 关键字用法：loop 四段式遍历 / or…of 按首字符分派 / ls_char_at 逐字取
loop (ls_bit64 i=0; i<n; i=i+1; ;) {
    ls_bit64 c = ls_char_at:src,idx:i;
    or (c == 36 /* $ */) { /* 立即数 → do_imm */ }
    or (c == 37 /* % */) { /* 寄存器/SIB → do_reg */ }
    or (c == 40 /* ( */) { /* 内存 → do_mem */ }
    or (c == 42 /* * */) { indirect = 1; }
    or (1) { /* 字母/_/. → 符号 → do_sym */ };
};
```
> 用到：`loop`（四段式 for）· `or…of`（if/else 链）· `ls_char_at`（取字节）· 位标志常量。

---

## 三、指令对照（52 条 → 连山编码分派）

> 连山做法：主分派是一个大 `or` 链（助记符字符串精确匹配），
> 每个分支调用对应编码函数。

**分派骨架**（关键字用法：`or` 链 + `match_kw`/`str_eq` + `call 编码函数`）：
```ls
open ls_bit64 encode:(As *a)mn:(ls_bit64)m,name:(ls_bit64)nm,nlen:(ls_bit64)n{
    or (str_eq:nm,n:"mov",3))  { return enc_mov:a; }
    or (str_eq:nm,n:"movq",4)) { return enc_movq:a; }
    or (str_eq:nm,n:"add",3))  { return enc_add:a; }
    or (str_eq:nm,n:"call",4)) { return enc_call:a; }
    // …其余 48 条同形…
    or (1) { return err_unknown_mnemonic:a; };
}
```

### 3.1 数据传送类
| AT&T | 样例 | 编码要点 | 连山语法/关键字怎么用 |
|---|---|---|---|
| `mov reg,reg` | `mov %rax, %rcx` | 89 /R；REX.W | `open ls_bit64 enc_mov_reg_reg:(As *a){...}` + 位运算拼 ModRM |
| `mov mem,reg` | `mov -8(%rbp), %rax` | 8B /R；mod=01/10 | `or (a.op0.kind==OP_MEM)` 分支 + `emit1/emit4` |
| `mov reg,mem` | `mov %rax, -16(%rbp)` | 89 /R | 同上，`or` 按源/目的类型互换 |
| `movq $imm,reg` | `movq $3, %rax` | C7 /0 id | `or (a.op0.kind==OP_IMM)` 分支 + 小立即用 83 |
| `movabs $imm64,reg` | `movabs $4609..., %rax` | 48 B8+rd io | `open ls_bit64 enc_movabs:(As *a)`，`ls_plat_store64` 写 8 字节 |
| `movl/movw/movb` | 按宽度 | 89/88/66 89 | `or` 按助记符后缀宽 `l`/`w`/`b` 选 opcode |
| `movzbq` | `movzbq %cl, %rax` | 0F B6 /R | `emit1:0x0F; emit1:0xB6;` + ModRM |
| `movslq` | `movslq …` | 63 /R | `emit1:0x63;` |
| `movsXq` 系列 | `movsbq/movswq` | 0F BE / 0F BF | `or` 分 `sbq`→BE `swq`→BF |

### 3.2 算术逻辑类
| AT&T | 样例 | 编码要点 | 连山语法/关键字怎么用 |
|---|---|---|---|
| `add reg,reg` | `add %rcx, %rax` | 01 /R | `open ls_bit64 enc_alu_reg_reg:(As *a,opc)`，opc 作参数传 |
| `sub reg,reg` | `sub %rcx, %rax` | 29 /R | 同上，传 `0x29` |
| `imul reg,reg` | `imul %rcx, %rax` | 0F AF /R | `emit1:0x0F; emit1:0xAF;` |
| `idiv reg` | `idiv %rcx` | F7 /7（前置 cqo） | `emit1:0x48; emit1:0x99;`(cqo) + `F7 /7` |
| `neg/not` | `neg %rax` | F7 /3、/2 | `or` 分 `/3` `/2` |
| `and/or/xor` | `and %rcx,%rax` | 21 /09 /31 | `or` 传不同 opc |
| `shl/shr/sar` | `sar %cl, %rax` | D3 /4,/5,/7 | `or` 按 CL 变体选 /4 /5 /7 |
| `sub $imm,reg` | `sub $80, %rsp` | 81 /5 id 或 83 /5 ib | `or (imm<128)` 选 83 短编码 |

**算术编码通用函数**（关键字用法：形参传 opc，函数体 `emit` + ModRM）：
```ls
open ls_bit64 enc_alu_reg_reg:(As *a)opc:(ls_bit64)opc{
    emit1:a,v:rex_w;        // REX.W
    emit1:a,v:opc;          // 01/29/21/09/31
    emit_modrm:a;           // 拼 ModRM
    return 0;
}
```

### 3.3 比较测试类
| AT&T | 样例 | 编码要点 | 连山语法/关键字怎么用 |
|---|---|---|---|
| `cmp reg,reg` | `cmp %rcx, %rax` | 39 /R | `enc_alu_reg_reg:a,opc:0x39` |
| `cmp $imm,reg` | `cmp $5, %rax` | 81 /7 id / 83 /7 ib | `enc_alu_imm:a,opc:0x81,reg:7` |
| `test reg,reg` | `test %rax, %rax` | 85 /R | `emit1:0x85;` + ModRM |
| `test $imm,reg` | `test $1, %rax` | F7 /0 | `emit1:0xF7;` + `/0` |

### 3.4 条件设置类（setcc）
| AT&T | 编码 | 连山语法/关键字怎么用 |
|---|---|---|
| `sete` | 0F 94 | `emit_cc:a,cc:0x94` |
| `setne` | 0F 95 | `emit_cc:a,cc:0x95` |
| `setg` | 0F 9F | `emit_cc:a,cc:0x9F` |
| `setge` | 0F 9D | `emit_cc:a,cc:0x9D` |
| `setl` | 0F 9C | `emit_cc:a,cc:0x9C` |
| `setle` | 0F 9E | `emit_cc:a,cc:0x9E` |
| `seta` | 0F 97 | `emit_cc:a,cc:0x97` |
| `setae` | 0F 93 | `emit_cc:a,cc:0x93` |
| `setb` | 0F 92 | `emit_cc:a,cc:0x92` |
| `setbe` | 0F 96 | `emit_cc:a,cc:0x96` |

**统一 setcc 函数**（关键字用法：cc 作参数，一条函数覆盖 10 条）：
```ls
open ls_bit64 emit_cc:(As *a)cc:(ls_bit64)cc{
    emit1:a,v:0x0F; emit1:a,v:cc; emit_modrm:a;   // /0，目标 r/m8=%cl
    return 0;
}
```

### 3.5 控制流类
| AT&T | 编码要点 | 连山语法/关键字怎么用 |
|---|---|---|
| `jmp label` | E9 rel32 | `emit1:0xE9;` + `add_reloc:a,BRANCH`（占 4 字节，第二趟回填） |
| `jmp *%rax` | FF /4 | `emit1:0xFF;` + `/4` |
| `je` | 0F 84 rel32 | `emit1:0x0F; emit1:0x84;` + BRANCH |
| `jne/jnz` | 0F 85 | 同上 `0x85` |
| `ja` | 0F 87 | 同上 `0x87` |
| `call label` | E8 rel32 | `emit1:0xE8;` + BRANCH |
| `push reg` | 50+rd | `emit1:(0x50+reg)` |
| `leave/ret` | C9 / C3 | `emit1:0xC9;` / `emit1:0xC3;` |

### 3.6 地址计算
| AT&T | 编码要点 | 连山语法/关键字怎么用 |
|---|---|---|
| `lea mem,reg` | 8D /R | `emit1:0x8D;` + ModRM；`(%rip)+sym` → SIGNED 重定位 |

### 3.7 浮点/SSE 类
| AT&T | 样例 | 编码要点 | 连山语法/关键字怎么用 |
|---|---|---|---|
| `movq %rax, %xmm0` | 搬 64 位到 xmm | 66 0F 6E /r | `emit1:0x66;0x0F;0x6E;` + ModRM |
| `movq %xmm0, %rax` | 搬回 | 66 0F 7E /r | `0x7E` |
| `movd %eax, %xmm0` | 32 位搬 | 66 0F 6E | 无 REX.W |
| `addsd/subsd` | 加/减 | F2 0F 58 / 5C | `emit2:a,v:0xF2;` 前缀函数分离 |
| `mulsd/divsd` | 乘/除 | F2 0F 59 / 5E | 同上 |
| `ucomisd` | 比较 | 66 0F 2E | `emit1:0x66;` 前缀 |
| `cvtsi2sdq` | 整数→双 | F2 REX.W 0F 2A | `emit` 多前缀 |
| `cvtss2sd` | f32→f64 | F3 0F 5A | `0xF3` 前缀 |
| `cvtsd2ss` | f64→f32 | F2 0F 5A | `0xF2` 前缀 |
| `cvttsd2si` | 双→整数 | F2 REX.W 0F 2C | `0xF2` + REX.W |

**发射原语**（关键字用法：一个小函数族，所有编码器都调它）：
```ls
open ls_bit64 emit1:(As *a)v:(ls_bit64)v{
    ls_plat_store1:a.buf + a.pos, v;    // 写 1 字节到缓冲
    a.pos = a.pos + 1;
    return 0;
}
```

---

## 四、伪指令对照

| AT&T | 样例 | 连山处理 | 连山语法/关键字怎么用 |
|---|---|---|---|
| `.text` | 切到代码段 | 设 cur_seg/cur_sect | `a.cur_seg = SEG_TEXT; a.cur_sect = SECT_TEXT;` |
| `.section a,b[,flags]` | cstring_literals | 解析段/节名，切当前节 | `split` 逗号 → `or` 比对 `__TEXT`/`__DATA` |
| `.section __DATA,__bss` | BSS 段 | 切 __DATA,__bss | `a.cur_sect = SECT_BSS;`（只增大小不占文件） |
| `.section __TEXT,__proof` | 证明段 | 切 __TEXT,__proof | `a.cur_sect = SECT_PROOF;` |
| `.globl sym` | `.globl _helper` | 标 EXTERN | `sym_set_ext:a,name` 置标志位 `open const ls_bit64 SYM_EXT = 1;` |
| `.p2align N` | `.p2align 3` | 按 2^N 对齐填充 0 | `loop` 补 `(1<<N)-pos%size` 个 0 |
| `.ascii "…"` | 无 NUL | 逐字节发射 | `loop` 遍历字符串 `strlen`+`ls_char_at`，转义 `or` 判定 |
| `.asciz "…"` | 带 NUL | 逐字节 + 末尾 0 | 同上 + 末尾 `emit1:a,v:0` |
| `.byte v` | 单字节 | 发射 1 字节 | `emit1:a,v:v;` |
| `.short v` | 2 字节 | 小端发射 | `emit1:(v&255); emit1:((v>>8)&255);`（`>>` 注意算术右移，掩码） |
| `.long v` | 4 字节 | 小端发射 | `loop` 4 次按字节发 |
| `.quad v` | 8 字节 | 整数/label/SUBTRACTOR | `or` 三分支：整数走 `ls_plat_store64`，label 走 UNSIGNED reloc，`A-B` 走 SUBTRACTOR |
| `.zero N` | N 个零 | 发射 N 个 0 | `loop` N 次 `emit1:a,v:0`（BSS 只增大小） |

**对齐示例**（关键字用法：`loop` + 位运算）：
```ls
open ls_bit64 do_p2align:(As *a)n:(ls_bit64)n{
    ls_bit64 align = 1 << n;                 // 2^N
    ls_bit64 pad = (align - (a.pos & (align - 1))) & (align - 1);
    loop (ls_bit64 i=0; i<pad; i=i+1; ;) { emit1:a,v:0; };
    return pad;
}
```

---

## 五、段/节映射对照

| AT&T 段指令 | Mach-O 段 | Mach-O 节 | 说明 | 连山语法/关键字怎么用 |
|---|---|---|---|---|
| `.text` | `__TEXT` | `__text` | 代码 | `open const ls_bit64 SECT_TEXT = 1;` |
| `__TEXT,__cstring,cstring_literals` | `__TEXT` | `__cstring` | 字符串 | `open const ls_bit64 SECT_CSTRING = 2;` |
| `__TEXT,__proof` | `__TEXT` | `__proof` | 证明段 | `open const ls_bit64 SECT_PROOF = 3;` |
| `__DATA,__bss` | `__DATA` | `__bss` | 全局变量 | `open const ls_bit64 SECT_BSS = 4;` |

节标志（`open const ls_bit64` 定义，位或组合）：
- `__text`：`S_ATTR_PURE_INSTRUCTIONS | S_ATTR_SOME_INSTRUCTIONS`
- `__cstring`：`S_CSTRING_LITERALS`

```ls
open const ls_bit64 S_ATTR_PURE_INSTRUCTIONS = 0x80000000;
open const ls_bit64 S_ATTR_SOME_INSTRUCTIONS = 0x00000400;
open const ls_bit64 S_CSTRING_LITERALS        = 0x00000002;
```

---

## 六、符号名形态对照

| AT&T 符号 | 含义 | 连山处理 | 连山语法/关键字怎么用 |
|---|---|---|---|
| `_name` | 全局函数/变量 | 进符号表，`.globl` 则 EXTERN | `sym_add:a,nm:` + 置 `SYM_EXT` 标志 |
| `.L_name_N` | 本地 label | 本地作用域，不导出 | 名字以 `.L` 开头 → `or (str_prefix:...".L")` 不置 EXT |
| `.Lstr_N` | 字符串 label | 指向 __cstring | `or` 判 `.Lstr` 前缀 → 记 SECT_CSTRING |
| `.Ljt_f_N` | 跳转表 base | 跳转表基址 | `or` 判 `.Ljt` 前缀 → 记 SECT_TEXT |
| `__ls_g_name` | 全局变量汇编名 | `.globl` 导出 | `or` 判 `__ls_g_` 前缀 → 记 SECT_BSS |
| `__TEXT`/`__DATA` | 段名 | 仅 .section 用 | 段解析时 `str_eq` 比对 |

**前缀判定**（关键字用法：`str_prefix` / `str_eq` + `or` 链）：
```ls
open ls_bit64 sym_kind_of:(ls_bit64)nm,n:(ls_bit64)n{
    or (str_prefix:nm,n:".Lstr",5)) { return SYM_STR; }
    or (str_prefix:nm,n:".Ljt",4))  { return SYM_JT; }
    or (str_prefix:nm,n:".L",2))    { return SYM_LOCAL; }
    or (str_prefix:nm,n:"__ls_g_",7)){ return SYM_GVAR; }
    or (1) { return SYM_GLOBAL; };
}
```

---

## 七、重定位类型判定对照

> 由引用上下文决定，参照 clang 产物 `otool -r` 实测。

| 引用写法 | 重定位类型 | 值（mo_reloc） | 连山语法/关键字怎么用 |
|---|---|---|---|
| `call _foo` | BRANCH(2) | `S + A - P - 4` | `add_reloc:a,type:RELOC_BRANCH`，写 4 字节占位 |
| `jmp .L_x` | BRANCH(2) | `S + A - P - 4` | 同上 |
| `je/jne/jnz/ja` | BRANCH(2) | `S + A - P - 4` | 同上 |
| `lea sym(%rip)` | SIGNED(1) | `S + A - P - 4` | `add_reloc:a,type:RELOC_SIGNED` |
| `mov sym(%rip)` | SIGNED(1) | `S + A - P - 4` | 同上 |
| `.quad label` | UNSIGNED(0) | `S + A` | `add_reloc:a,type:RELOC_UNSIGNED` |
| `.quad A - B` | **SUBTRACTOR(5)+UNSIGNED** | `S1 - S2 + A` | `add_reloc:a,type:RELOC_SUBTRACTOR`（⚠️ LSL 待支持） |

```ls
open const ls_bit64 RELOC_UNSIGNED   = 0;
open const ls_bit64 RELOC_SIGNED     = 1;
open const ls_bit64 RELOC_BRANCH     = 2;
open const ls_bit64 RELOC_SUBTRACTOR = 5;

// 判定：RIP 相对 → SIGNED；call/jmp/jcc → BRANCH；.quad 单符号 → UNSIGNED；.quad A-B → SUBTRACTOR
open ls_bit64 reloc_kind:(As *a)ref_kind:(ls_bit64)rk{
    or (rk == REF_RIP))       { return RELOC_SIGNED; }
    or (rk == REF_BRANCH))    { return RELOC_BRANCH; }
    or (rk == REF_QUAD_ONE))  { return RELOC_UNSIGNED; }
    or (rk == REF_QUAD_SUB))  { return RELOC_SUBTRACTOR; }
    or (1) { return RELOC_UNSIGNED; };
}
```

---

## 八、连山实现范式对照（关键技巧）

汇编的「语法」高度规整，连山全部能原生表达。以下是「AT&T 结构 → 连山关键字/语法」范式：

| AT&T 结构 | 连山语法/关键字怎么用 |
|---|---|
| 助记符匹配 | `or` 链 + `str_eq:src,n:"mov",3`（也可 `match_kw`，编译器已用） |
| 行切分 | `loop` 扫字符，`ls_char_at` 找 `:`(label)/首个空格(指令)/`#`(注释) |
| 操作数按逗号切 | `loop` 记括号深度，深度==0 时遇 `,` 分割 |
| 寄存器名→编号 | `open` 函数 + `or` 链 `str_eq` 映射 → `return` 编号 |
| 数字串→整数 | `str_to_int:src`（基础库函数） |
| 累加节大小 | `loop (; i<count; ; ;)` 遍历，`a.size += instr_len` |
| 两趟扫描 | 两个 `open` 函数：pass1 收 label+算大小；pass2 定址+回填 |
| 符号表 | 扁平 SoA：`open ls_bit64 g_sym_name[256]; g_sym_val[256];` 模块级数组 |
| 写字节到缓冲 | `ls_plat_store1:a.buf + a.pos, v;`（**不用 `*buf[i]`**） |
| 编码分派 | 大 `or` 链：助记符 + 操作数 kind → `call` 编码函数 |
| ModRM 组装 | 位运算 `emit1:(mod<<6) | (reg<<3) | rm;` 连山 `<<`/`|` 支持 |
| 错误定位 | 记 `a.cur_line`/`a.cur_col`，`ls_print_str_fd` 报 `文件:行:列: 错误` |
| 内存分配 | `ls_arena_init()` 先调，再 `ls_alloc:n` 拿缓冲（**不调 arena → SIGBUS**） |
| 结构体 | `bitGroup As { ls_bit64 pos; ... };` + `As *a = ls_alloc:sizeof;` |

**结构体定义范式**（关键字用法：`bitGroup` = C 的 struct）：
```ls
bitGroup As {
    ls_bit64 buf;
    ls_bit64 pos;
    ls_bit64 size;
    ls_bit64 cur_sect;
    ls_bit64 cur_line;
    ls_bit64 cur_col;
};
```

---

## 九、禁/坑对照（写 LSA 必避）

| 坑 | 说明 | 连山语法/关键字正确写法 |
|---|---|---|
| `*buf[i]` 先下标再解引用 | 连山不可靠 | `ls_plat_store1:buf + i, v;` / `ls_plat_load64:buf + i;` |
| `&arr[0]` | 不支持 | 用数组裸名当首地址，或 `open ls_bit64 *p = &简单变量;` |
| 参数 > 11 个 | 静默丢参 | 用 `bitGroup` 打包，传结构指针 `f:(As *a)` |
| 枚举值当绑定实参 | 报「实参数量不对」 | `open const ls_bit64 X = 9;` 代替 enum 值 |
| `>>` 算术右移 | 负数补 1 | 逻辑右移：`(x>>r) & ((1<<(64-r))-1)` |
| 十进制大数乘法 | 超 2^62 算错 | 一律写十六进制：`open const ls_bit64 V = 0xFF51AFD7ED558CCD;` |
| 用无符号判负 | `v < 0` 恒假 | 用 `ls_bit64_symbol v;` 再 `or (v < 0)` |
| 成员访问基是调用 | 编出错地址 | 先落变量：`As *a = get_as:x; a.pos;`（不能 `get_as:x.pos`） |
| 忘记 `ls_arena_init` | `ls_alloc` 返 0 写内存 SIGBUS | 程序开头先 `ls_arena_init:();` |
| 无意义 `;` / `loop(){}` 后加分号 | 报错 | `loop (a;b;c; ;) { … }` 末尾**不加** `;` |

---

*文档版本：v0.2 · 2026-12-14 · 样例均来自 main_ls_bin4 真实产物 · 每表已加「连山语法/关键字怎么用」列*
