> ⚠️ **已废弃（2026-12-22 定案 H）**：LSA 不再自持 `.ls` 分支，`src/as_ls.ls` 已删。
> 现行方案见 `docs/开发文档_连山汇编器管道方案.md`。

# 需求：汇编器直接读 `.ls` 源文件（§三 3.2）

> 来源：原 `LianShan_self_bootstrap/docs/立项_FALSE_FUNC_ASSEMBLER_JSON结构体.md` §三 3.2（该立项文档 2026-12-20 已删；见 `LianShan_self_bootstrap/docs/config功能.md`）
> 提出：2026-12-20 11:37（拍板：**汇编器的功能由汇编器去做，这里只提需求，形成文档保存到汇编器中**）
> 状态：⏳ 需求文档（未实现）

---

## 一、现状

LSA 现在只吃 JSON：

```
ls 源文件 --[编译器 as_emit_json]--> libls_platform.json --[LSA as_json→as_decode→as_enc→as_macho]--> .o
                                         ^^^^^^^^^^^^^^^^
                                         目前唯一的入口
```

- `src/as_main.ls` 入口：`LSA <input.json> -o <output.o>`
- `src/as_json.ls`（148 行）手写 JSON 解析，只认 `libls_platform.json` 契约结构
- **没有** `.ls` 源文件前端

## 二、需求（立项 §三 3.2 原文）

| # | 规则 |
|---|---|
| 1 | LSA **只识别 `FALSE_FUNC_ASSEMBLER_*`** 前缀；遇到 `FALSE_FUNC_*`（非 ASSEMBLER）**跳过** |
| 2 | 普通函数中调用伪函数 → 报错 **`普通函数禁止调用伪函数`**（同编译器侧 3.1#2） |
| 3 | `FALSE_FUNC_*` 内调用 `FALSE_FUNC_*` → **按编译器函数规则编译，提取返回**（同一条调用：编译器报错、汇编器放行） |
| 4 | `FALSE_FUNC_*` 内调用普通函数 → **按编译器函数规则编译，提取返回**（同上） |

> 核心口径：**各管各的前缀，不能越界**。同一份 `.ls`，编译器与汇编器可以给不同结果。

## 三、实现路线（立项 §3.3  15:48 原话）

1. **直接复制完整的编译器**到汇编器
2. 根据汇编器的特殊功能，**删除没用的，只保留汇编器能用的**
3. **对接汇编器的指令集、关键词**等信息

→ 即：**LSA = 迷你编译器（前端 + 少量后端）+ as_encode（自己的编码器）**

## 四、与现有 JSON 入口的关系

- 现状 `libls_platform.json` 入口**保留**（编译器产 JSON → LSA 编码，现在是主链路，MAIN.sh 也走这条）
- 新增 `.ls` 入口是**第二条**入口（让 LSA 能直接读源码，不经编译器产 JSON）
- 建议：按输入文件后缀分流（`.json` → 旧路径；`.ls` → 新前端）

## 五、编译器侧已经具备（可直接参考/复用）

自举版（`LianShan_self_bootstrap/src/parser.ls`）已落地：

- **JSON 对象字面量语法**（立项 §4.1）：`{ "k": v, ... };` → `AST_JSON_OBJ = 41`
  - 判定：`{` + STRING_LIT + `:` 三个 token
  - 产出：`as_emit_json` 里 `raw` 文本
- **三条报错**（立项 §三 3.1 规则 2/3/4）：`普通函数禁止调用伪函数` / `暂不支持伪函数逻辑调用` / `暂不支持伪函数调用普通函数`
- **固定值约束**（立项 §4.3）：汇编伪函数实参必须是编译期常量，否则
  `伪函数实参必须是固定值（不能是动态值）`
- **伪函数识别**：`FALSE_FUNC_`(11 字节) / `FALSE_FUNC_ASSEMBLER_`(21 字节) 前缀
- 汇编伪函数体内放行：反引号文本 / 助记符指令 / JSON 对象 / ASSEMBLER 伪函数调用

C 版（`LianShan_GCC/src/parser/parser.c`）：
- `parser_note_false_func`(3933-4024)、`is_assembler_instr_stmt`、`parser_check_call_rec`
- JSON 对象字面量 parser 尚未同步（只有 ast.h 的 `AST_JSON_OBJ = 41` 枚举）

## 六、验收标准（建议）

1. `LSA foo.ls -o foo.o` 能跑通（不经编译器产 JSON）
2. 同一份 `.ls`：`LSA` 与 `编译器 → JSON → LSA` 两条路的 `.o` 一致（至少 enc 结果一致）
3. 规则 1：`FALSE_FUNC_*`（非 ASSEMBLER）被跳过，不报错不产出
4. 规则 2：普通函数里调伪函数 → 报 `普通函数禁止调用伪函数`
5. 规则 3/4：伪函数内互调 / 调普通函数 → 不报错（与编译器相反）
6. 现有 JSON 入口的 e2e（`tests/e2e/run_e2e.sh`）不回归

## 七、注意

- LSA 侧同样受**连山语法铁律**约束（无 for / 无 if / 注释只 `//` / 函数参数 ≤ 11 /
  struct 单层 ≤ 64 字段 / `match_kw` 分块按长度 n …）
- LSA 工程有自己的流程：`bash LSA_MAIN.sh`（C 版编译 → 自举版编译 → 对比 → e2e → 提交 → 复制到 9 个兄弟工程）
- **本需求文档不修改 LSA 源码**（只提需求）；实现时按 LSA 工程的流程走

---

*提出：2026-12-20 11:37 · 依据：原立项文档 §三 3.2/§3.3（文档已删）*

---

## 八、2026-12-20 15:00–16:20 实测发现的新缺口（写在本文档，供后续实现参考）

> 背景：实测「LSA 产物 + LSL 链 → 跑」全链路（cwd 实验目录 `/private/tmp/m3eco/m1/`，未改任何仓库代码）。
> 结论：**LSA 现在只能产「伪函数」的 .o，普通函数全缺** —— 这条就是「汇编器直接读 `.ls`」要做的事，但细节要记清楚。

### 8.1 缺口 A：JSON 只含汇编伪函数 → LSA 产物里没有 `_main`

- 编译器侧 `as_emit_json`（C 版 `src/ir/as_lower.c:372` / 自举版 `src/as_lower.ls:881`）开头就是
  `n_asm==0 → return 0`：**只序列化带 `asm_prog` 的 `FALSE_FUNC_ASSEMBLER_*` 伪函数**，普通函数（`main` 等）不写 JSON。
- 实测：`mod.ls` = `main` + `FALSE_FUNC_ASSEMBLER_half` → `m3e -S` 常出 `libls_platform.json`（只有 half）
  → `LSA libls_platform.json -o mod_lsa.o` → `nm` 只有 `T _half`，**无 `_main`**。
- 用 LSL 链：`LSL mod_lsa.o start.o libls_baselib.a libls_platform.a -o x` →
  `lsld: weak-undef _main` → 链接「成功」但 `start.o` 里 `call _main` 的地址被解析成 0 → 跑起来 **rc=139**。
- 对照：同一份 `.s` 用 `clang -c` 出 `.o` → `LSL ... start.o libs...` → 输出 `json-test` **rc=0**。
  → **不是链接器的错**；是 LSA 的输入（JSON）里没有普通函数。
- 所以「LSA 产物 + LSL 链 → 跑」要成立，前提就是**本文档要做的事**：LSA 直接读 `.ls` 源文件
  （能解析普通函数并产出它们的机器码），或者 JSON 契约扩到覆盖普通函数。**两者都是新活。**

### 8.2 缺口 B：伪函数符号名，两条路不一致（带不带模块前缀）

| 路径 | 符号名（`nm`） |
|---|---|
| `m3e -S` → `clang -c` | `T _mod_FALSE_FUNC_ASSEMBLER_half`（**带模块前缀 `_mod_`**） |
| `LSA libls_platform.json -o` | `T _half`（**去掉了 `FALSE_FUNC_ASSEMBLER_` 前缀，也不拼模块前缀**） |

- 根源：`src/as_decode.ls` 的 `fn_define_symbol`（约 787–810 行）：
  `str_has_prefix:pfx,len:21` 命中「`FALSE_FUNC_ASSEMBLER_`」→ `nm = nm + 21; nl = nl - 21;`
  → 再去掉模块前缀的 `FALSE_FUNC_ASSEMBLER_half` 就只剩 `_half`。
- 实测混链：`LSL combo_lsa.o combo_clang.o start.o libls_*.a -o combo_mix` → 能链上、输出 `combo-ok` rc=0
  （两个名字不同，没撞名，但**同一函数有两份实现**）。
- 这是「**两条入口产出的 .o 不一致**」的问题，验收标准 §六.2（两条路的 .o 一致）会挂在这条上。

### 8.3 缺口 C：JSON 里 `name` 不带模块前缀，LSA 也无从拼

- `libls_platform.json`：`functions[].name = "FALSE_FUNC_ASSEMBLER_half"`（无 `mod` 前缀，只顶层 `"module":"mod"`）。
- LSA 没拿 `module` 去拼前缀（`as_decode.ls` 里 `module` 字段目前只是解析）。
- 要统一的话二选一：① JSON 的 `name` 写成 `mod_FALSE_FUNC_ASSEMBLER_half`；② LSA 用顶层 `module` 拼前缀。
  **未经拍板，这里只记录，没改。**

### 8.4 与现有 §一–§七 的关系（判断）

| 本文件已有 | 本次新发现 | 是否同一问题 |
|---|---|---|
| §一 现状：LSA 只吃 JSON，没有 `.ls` 前端 | 缺口 A：JSON 只含伪函数、普通函数进不了 LSA | **同一件事的两种表现**——文档记的是「入口只有一个（JSON）」，实测给出的是「所以 .o 里缺 `_main`」。缺口 A 是「直接读 .ls」要解决的**动机证据**，不是新需求。 |
| §二 规则 1–4、§三 路线、§四 两入口并存 | —— | 无冲突；缺口 A 不改变路线 |
| §六 验收标准 2「两条路的 .o 一致」 | 缺口 B（前缀不一致）+ 缺口 C（JSON 无前缀） | **新发现，文档里没写**；这是验收标准 2 的一个具体拦路点，建议实现时先处理。 |
| §七 约束/流程 | 实测确认（`普通函数禁止调用伪函数` 报错行 13:43，与规则 2 一致） | 与文档一致，无冲突 |

**汇总**：
- **缺口 A = 与文档现有记录「同一个问题的延伸」**（文档说「LSA 没有 .ls 前端 / 只走 JSON 入口」；实测写明了后果：JSON 不含普通函数 → `.o` 缺 `_main`）。
- **缺口 B、C = 文档里没有的新发现问题**（伪函数符号名两路口径不一致 / JSON 的 name 不带模块前缀），需要定口径（统一带前缀 or 不带）。

### 8.5 附：本轮实测命令（可复现，均为临时目录）

```sh
cd /private/tmp/m3eco/m1
# 1) JSON 只含伪函数
/private/tmp/m3eco/m3e mod2.ls -S -o mod2.s      # 产 libls_platform.json（只有 half）
/Users/zihua/Desktop/LianShan_Assembler/LSA libls_platform.json -o mod_lsa.o
nm mod_lsa.o                                     # → T _half  （无 _main）
# 2) clang 对照能跑
clang -c mod2.s -o mod2_clang.o
/Users/zihua/Desktop/LianShan_self_bootstrap/LSL -v mod2_clang.o start.o \
  /Users/zihua/Desktop/LianShan_self_bootstrap/libls_baselib.a \
  /Users/zihua/Desktop/LianShan_self_bootstrap/libls_platform.a -o m2c   # → json-test rc=0
# 3) LSA 产物链 LSL → weak-undef _main → rc=139
/Users/zihua/Desktop/LianShan_self_bootstrap/LSL -v mod_lsa.o start.o ... -o x  # lsld: weak-undef _main
```

*记录：2026-12-20 16:20 · 依据：`docs/生态对接.md` §7（自举版）+ 本目录 cwd 实测*

---

## 九、实现状态（2026-12-20 18:45 · 落盘 665ddc9 / 738c3f7 / 2591d89）

### 9.1 需求 §二 四条规则

| # | 规则 | 状态 | 说明 |
|---|---|---|---|
| 1 | 只识别 `FALSE_FUNC_ASSEMBLER_*`；`FALSE_FUNC_*`（非 ASSEMBLER）**跳过** | ⚠️ **未做** | 现有 `.ls` 路线走**完整编译管线**（sema→ir→codegen→.s→as_stext），把整份 `.ls` 的全部函数都编进 `.o`：`rule1.ls`（`FALSE_FUNC_foo` + `FALSE_FUNC_ASSEMBLER_half`）→ `nm` 同时有 `_rule1_FALSE_FUNC_foo` 和 `_rule1_FALSE_FUNC_ASSEMBLER_half`。**要补**：在 `ir`/`codegen` 前按 `AST_FLAG_FUNC_IS_ASSEMBLER` 过滤函数（或在 `as_stext` 层丢弃非 ASSEMBLER 函数）。 |
| 2 | 普通函数中调用伪函数 → 报 `普通函数禁止调用伪函数` | ✅ 已做 | parser 自带 `check_call_rec` 报错；实测 `t_rule2.ls` → `LSA: .ls 语法错误普通函数禁止调用伪函数`，未产 `.o` |
| 3 | `FALSE_FUNC_*` 内调 `FALSE_FUNC_*` → 放行 | ✅ 已做 | parser 新增 `p_lsa_mode` 开关（`parser_set_lsa_mode:1`，`as_ls_compile` 里设）→ `check_call_rec` 两处条件加 `&& p_lsa_mode == 0`；ir 侧 `or (body != 0 && ((flags & AST_FLAG_FUNC_IS_ASSEMBLER) != 0))` 防止把普通伪函数体喂给 `as_lower_block` |
| 4 | `FALSE_FUNC_*` 内调普通函数 → 放行 | ✅ 已做 | 同上（实测 `r34.ls`: helper + FALSE_FUNC_foo→helper + FALSE_FUNC_BAR→FALSE_FUNC_foo → rc=0，4 符号输出） |

### 9.2 需求 §六 验收标准

| # | 标准 | 状态 | 说明 |
|---|---|---|---|
| 1 | `LSA foo.ls -o foo.o` 跑通 | ✅ 已做 | `src/as_main.ls` 按后缀分流（`.ls` → `as_ls_compile`；`.json` → 旧路径） |
| 2 | 同一份 `.ls` 两条路 `.o` 一致 | ⚠️ **部分** | 伪函数那条**一致**（符号名 `_<mod>_FALSE_FUNC_ASSEMBLER_x`、`__text`、`__lsfinger` 逐字节对得上，如 `m3.ls` `04cc c7ec ee24 9006`）。**但** `.ls` 路线还多出普通函数（`_main` 等）而 JSON 路线没有 → 「整份 .o」不一致。JSON 契约只装汇编伪函数（就是缺口 A 的遗留）。 |
| 3 | 规则 1：`FALSE_FUNC_*` 跳过 | ⚠️ 未做 | 同 9.1 #1 |
| 4 | 规则 2：报错 | ✅ 已做 | 同 9.1 #2 |
| 5 | 规则 3/4：放行 | ✅ 已做 | 同 9.1 #3/#4 |
| 6 | 现有 JSON e2e 不回归 | ✅ `PASS=8 FAIL=0` | t4 的 drv.c 改调 `t_auto_FALSE_FUNC_ASSEMBLER_helper`（新符号口径） |

### 9.3 需求 §八 缺口

| 缺口 | 状态 | 说明 |
|---|---|---|
| **A**：`.o` 缺 `_main` | ✅ 已做 | `.ls` 路线走完整编译管线（`sema.ls` 5100 行 + `ir.ls` 7155 行 + `codegen.ls` 2836 行，从自举版拷入）→ 输出 `.s` 文本 → 新模块 `src/as_stext.ls`（.s 文本→伪指令/指令，喂 as_decode）→ `.o` 含 `_main` |
| **B**：符号名两路不一致 | ✅ 已做 | 统一为 `_<module>_<name>`（`main` → `_main`）；`as_decode.fn_define_symbol` 重写（有 `module` 字段走新口径，无则旧口径，兼容旧 JSON 用例） |
| **C**：JSON `name` 无模块前缀 | ✅ 已做 | LSA 用 JSON 顶层 `"module"` 拼前缀（不要求改 JSON 的 name） |

### 9.4 指纹对齐（口径「编译器编译的函数是有哈希指纹的」）

- C 版 `src/ir/as_lower.c`：`as_emit_json` 函数对象加 `"hash": <body_hash>`（`738c3f7`，重编 `GCC_ls_bin`）
- 自举版 `src/as_lower.ls` + `src/main.ls`：同样加 hash 输出（`2591d89`）—— **main_ls_bin4 尚未重编**
- LSA `src/as_decode.ls`：新增 `fp_reset/fp_add/fp_emit`，写 `SECT_FINGER`（`__TEXT,__lsfinger`）：
  魔数 `LSFINGER1` 9B + u32 ver=1 + u32 n + 每条 `short len + name + u64 hash` + `LSFINGERE`
  - 指纹名：`main` → `main`；其余 `_<module>_<name>`（去掉前导 `_`），与 codegen.ls 逐字节一致
- 实测：`t_auto` JSON 路线 `__lsfinger` ≡ `clang -c t_auto.s` 的 `__lsfinger`（逐字节）

### 9.5 其它已改（工程向）

- `src/as_reloc.ls`：段表扩到 7 段（`SECT_FINGER=6`, `SECT_COUNT=7`），三表动态扩容
- `src/as_macho.ls`：`__lsfinger` 节进 `__TEXT` 段；`align_up` → `mo_align_up`（撞 sema 的同名）
- `src/ir.ls`：局部 `mm` → `modmem`（撞 as_decode 全局 `mm` 函数）；`as_lower_block` 加 ASSEMBLER 守卫
- `src/as_stext.ls`（新）：逐行解析 `.s`（伪指令 → `dispatch_dir`；标签；指令 → `dispatch_raw`）；NUL 结尾 op 缓冲 `st_opbuf`；`clear_ab` 清脏操作数状态；`st_skip_mode` 跳过未知节
- `src/as_ls.ls`（新）：`.ls` 入口 `as_ls_compile`（完整管线）+ 旧的 `as_ls_run`
- `src/as_main.ls`：后缀分流
- `tests/e2e/run_e2e.sh`：t4 符号口径更新

### 9.6 未做 / 待拍板

- [ ] **规则 1**（`FALSE_FUNC_*` 跳过）未做 —— 需要在管线前按 `AST_FLAG_FUNC_IS_ASSEMBLER` 过滤
- [ ] 验收 2「两条路 `.o` 一致」：`__text`+`__lsfinger`+伪函数符号已一致，但 `.ls` 路线多普通函数（JSON 契约限）
- [ ] 自举版 `main_ls_bin4` 重编（跑 `MAIN.sh`：五级自举 + C tests + git + cp 9 下游）—— **等通知**
- [ ] 旧 `as_ls_run`/`asls_emit_fn`/`emit_stmt` 等手工编码路径仍在 `as_ls.ls` 里（未清）

*记录：2026-12-20 18:45*
