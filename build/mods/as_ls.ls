// ============================================================
// as_ls.ls —— LSA 的 .ls 源文件直接入口（需求 docs/需求_汇编器直接读ls源文件.md）
//
//   路线（立项 §3.3）：把自举版编译器前端（lexer + parser + ast_def）搬进 LSA，
//   按汇编器口径筛函数、只把「FALSE_FUNC_ASSEMBLER_*」的函数体编成机器码，
//   走 as_decode 的 raw 文本路径（dispatch_raw）。
//
//   规则（需求 §二）：
//     1) 只识别 FALSE_FUNC_ASSEMBLER_*；遇到 FALSE_FUNC_*（非 ASSEMBLER）跳过
//     2) 普通函数中调用伪函数 → 报 普通函数禁止调用伪函数（留给后续）
//     3) FALSE_FUNC_* 内调用 FALSE_FUNC_* → 按编译器规则（留给后续）
//     4) FALSE_FUNC_* 内调用普通函数 → 按编译器规则（留给后续）
// ============================================================
module as_ls;

import ls_platform;
import lexer;
import parser;
import ast_def;
import as_decode;
import as_reloc;
import as_enc;
import sema;
import ir;
import codegen;
import as_stext;

// ============================================================
// 字符串工具
// ============================================================
open ls_bit64 asls_streq_lit:(ls_bit64)ptr,(ls_bit64)len,(ls_bit64)lit,(ls_bit64)litlen{
    or (len != litlen){ return 0; };
    ls_bit64 i = 0;
    loop (; i < len ; ; ;) {
        ls_bit64 a = ls_plat_load1:(ptr + i);
        ls_bit64 b = ls_plat_load1:(lit + i);
        or (a != b){ return 0; };
        i = i + 1;
    };
    return 1;
}

// 前缀判定（无长度版：len 参）
open ls_bit64 asls_has_prefix:(ls_bit64)ptr,(ls_bit64)len,(ls_bit64)lit,(ls_bit64)litlen{
    or (len < litlen){ return 0; };
    ls_bit64 i = 0;
    loop (; i < litlen ; ; ;) {
        ls_bit64 a = ls_plat_load1:(ptr + i);
        ls_bit64 b = ls_plat_load1:(lit + i);
        or (a != b){ return 0; };
        i = i + 1;
    };
    return 1;
}

// ============================================================
// 文本缓冲（AT&T 文本拼装）—— 静态大缓冲（按函数最大 64KB）
// ============================================================
ls_bit64 glb;
ls_bit64 gll;      // 当前长度

open ls_bit64 tb_ch:(ls_bit64)c{
    ls_plat_store1:(glb + gll), v:c;
    gll = gll + 1;
    return 0;
}

open ls_bit64 tb_str:(ls_bit64)ptr,(ls_bit64)len{
    ls_bit64 i = 0;
    loop (; i < len ; ; ;) {
        ls_bit64 c = ls_plat_load1:(ptr + i);
        tb_ch:c;
        i = i + 1;
    };
    return 0;
}

open ls_bit64 tb_lit:(ls_bit8 *)s{
    ls_bit64 p = s;
    ls_bit64 n = 0;
    loop (; ; ; ;) {
        ls_bit64 c = ls_plat_load1:(p + n);
        or (c == 0){ loopStop; };
        tb_ch:c;
        n = n + 1;
    };
    return 0;
}

// 十进制（无符号）整数
open ls_bit64 tb_uint:(ls_bit64)v0{
    ls_bit64 v = v0;
    or (v == 0){
        tb_ch:48;
        return 0;
    };
    ls_bit64 tmpv = ls_alloc:32;
    ls_bit64 n = 0;
    loop (; v > 0 ; ; ;) {
        ls_bit64 d = v % 10;
        ls_plat_store1:(tmpv + n), v:(d + 48);
        n = n + 1;
        v = v / 10;
    };
    ls_bit64 i = 0;
    loop (; i < n ; ; ;) {
        ls_bit64 c = ls_plat_load1:(tmpv + n - 1 - i);
        tb_ch:c;
        i = i + 1;
    };
    return 0;
}

// 有符号整数（最高位判负 + 取反）
open ls_bit64 tb_int:(ls_bit64)v0{
    ls_bit64 v = v0;
    ls_bit64 hi = 9223372036854775808;
    or (v >= hi){
        tb_ch:45;
        v = 0 - v;
    };
    tb_uint:v;
    return 0;
}

// 把名字（ptr,len）写到临时 NUL 缓冲（给 reg_lookup64 用）
open ls_bit64 name_nul:(ls_bit64)ptr,(ls_bit64)len{
    ls_bit64 nb = ls_alloc:(len + 2);
    ls_bit64 i = 0;
    loop (; i < len ; ; ;) {
        ls_bit64 c = ls_plat_load1:(ptr + i);
        ls_plat_store1:(nb + i), v:c;
        i = i + 1;
    };
    ls_plat_store1:(nb + len), v:0;
    return nb;
}

// 是否寄存器名（返回 1/0）
open ls_bit64 is_reg_nm:(ls_bit64)ptr,(ls_bit64)len{
    ls_bit64 nb = name_nul:ptr,len:len;
    reg_lookup64:nb;
    ls_bit64 ok = reg_last_ok:;
    return ok;
}

// ============================================================
// 操作数 AST 节点 → AT&T 文本
//   AST_INT_LIT → $N
//   AST_IDENT   → 寄存器 %name / 其它符号名
// ============================================================
open ls_bit64 emit_operand:(Parser *)p,(ls_bit64)n{
    ls_bit64 k = get_ast_kind:p,id:n;
    or (k == AST_INT_LIT){
        tb_ch:36;
        ls_bit64 iv = get_ast_int:p,id:n;
        tb_int:iv;
        return 1;
    };
    or (k == AST_IDENT){
        ls_bit64 np = get_ast_name_ptr:p,id:n;
        ls_bit64 nl = get_ast_name_len:p,id:n;
        ls_bit64 ir = is_reg_nm:np,len:nl;
        or (ir == 1){ tb_ch:37; };
        tb_str:np,len:nl;
        return 1;
    };
    return 0;
}

// ============================================================
// 一条语句（EXPR_STMT → AST_CALL）→ AT&T 文本
//   返回 1=成功 0=不支持
// ============================================================
open ls_bit64 emit_stmt:(Parser *)p,(ls_bit64)s0{
    ls_bit64 s = s0;
    or (s == 0){ return 0; };
    ls_bit64 sk = get_ast_kind:p,id:s;
    or (sk == AST_EXPR_STMT){
        s = get_ast_child1:p,id:s;
    };
    or (s == 0){ return 0; };
    ls_bit64 k2 = get_ast_kind:p,id:s;
    or (k2 == AST_STRING_LIT){
        ls_bit64 sp = get_ast_name_ptr:p,id:s;
        ls_bit64 sl = get_ast_name_len:p,id:s;
        tb_str:sp,len:sl;
        return 1;
    };
    or (k2 != AST_CALL){ return 0; };
    ls_bit64 callee = get_ast_child1:p,id:s;
    or (callee == 0){ return 0; };
    ls_bit64 np = get_ast_name_ptr:p,id:callee;
    ls_bit64 nl = get_ast_name_len:p,id:callee;
    or (np == 0){ return 0; };
    tb_str:np,len:nl;
    ls_bit64 na = ast_child_count:p,id:s;
    ls_bit64 i = 0;
    loop (; i < na ; ; ;) {
        ls_bit64 a = ast_child:p,id:s,i:i;
        or (i == 0){
            tb_ch:32;
        };
        or (i != 0){
            tb_lit:", ";
        };
        ls_bit64 ok = emit_operand:p,n:a;
        or (ok == 0){ return 0; };
        i = i + 1;
    };
    return 1;
}

// ============================================================
// 入口：喂 .ls 源文本（src, srclen）
//   返回 0=成功 / 非 0=失败（asm_err_n 里也有记录）
// ============================================================
open ls_bit64 as_ls_run:(ls_bit64)src,(ls_bit64)srclen{
    ls_arena_init:16777216;
    Parser *p = parser_new:src,src_len:srclen,init_cap:256;
    parser_tokenize:p;
    ls_bit64 st1 = p.status;
    or (st1 != 0){
        ls_bit64 elf1 = "LSA: .ls 词法错误: ";
        ls_bit64 enl1 = "\n";
        ls_plat_write:2, buf:elf1, n:21;
        ls_plat_write:2, buf:p.err_msg_ptr, n:p.err_msg_len;
        ls_plat_write:2, buf:enl1, n:1;
        return 1;
    };
    parser_set_lsa_mode:1;
    ls_bit64 mid = parse_module:p;
    ls_bit64 st2 = p.status;
    or (st2 != 0){
        ls_bit64 esf1 = "LSA: .ls 语法错误: ";
        ls_bit64 enl2 = "\n";
        ls_plat_write:2, buf:esf1, n:21;
        ls_plat_write:2, buf:p.err_msg_ptr, n:p.err_msg_len;
        ls_plat_write:2, buf:enl2, n:1;
        return 1;
    };
    asm_setup:;
    gll = 0;
    ls_bit64 glcb = ls_alloc:65536;
    glb = glcb;
    ls_bit64 nf = ast_child_count:p,id:mid;
    ls_bit64 fi = 0;
    loop (; fi < nf ; ; ;) {
        ls_bit64 fn = ast_child:p,id:mid,i:fi;
        ls_bit64 fk = get_ast_kind:p,id:fn;
        or (fk == AST_FUNC_DECL){
            ls_bit64 fl = get_ast_flags:p,id:fn;
            ls_bit64 isasm = fl & AST_FLAG_FUNC_IS_ASSEMBLER;
            or (isasm != 0){
                // FALSE_FUNC_ASSEMBLER_* → 编码它的函数体
                asls_emit_fn:p, fn:fn;
            };
        };
        fi = fi + 1;
    };
    return 0;
}

// ============================================================
// 编码一个 FALSE_FUNC_ASSEMBLER_* 函数
// ============================================================
open ls_bit64 asls_emit_fn:(Parser *)p,(ls_bit64)fn{
    ls_bit64 np = get_ast_name_ptr:p,id:fn;
    ls_bit64 nl = get_ast_name_len:p,id:fn;
    // 设置函数名 + exported（compiler JSON 里 exported 恒 true）
    as_fn_set:np,nl: nl,exp:1;
    as_sect_set:SECT_TEXT;
    fn_define_symbol:;
    ls_bit64 body = get_ast_child2:p,id:fn;
    or (body == 0){ return 0; };
    ls_bit64 ns = ast_child_count:p,id:body;
    ls_bit64 si = 0;
    loop (; si < ns ; ; ;) {
        ls_bit64 s = ast_child:p,id:body,i:si;
        or (s == 0){ loopStop; };
        gll = 0;
        ls_bit64 ok = emit_stmt:p,s:s;
        or (ok == 1){
            // 编码前保证 TEXT 段有余量
            ls_bit64 tlen = sec_len_g:SECT_TEXT;
            ls_bit64 need = tlen + 64;
            ls_bit64 cap = sec_cap_g:SECT_TEXT;
            or (need > cap){
                ls_bit64 oldbase = sec_buf_g:SECT_TEXT;
                ls_bit64 off = (enc_pos:) - oldbase;
                sec_grow:SECT_TEXT, need:need;
                ls_bit64 nb2 = sec_buf_g:SECT_TEXT;
                enc_rebase:nb2, off:off;
            };
            as_raw_set:glb,gll:gll;
            as_kind_raw_set:1;
            dispatch_raw:0;
            ls_bit64 wp = enc_pos:;
            sec_sync_text:wp;
        };
        si = si + 1;
    };
    return 0;
}


// ============================================================
// ★ 2026-12-20：完整管线（sema → ir → codegen → .s 文本 → as_stext）
//   走这条路就能编普通函数（_main 等）—— 缺口 A。
//   返回 0 成功 / 非 0 失败
// ============================================================
ls_bit64 asls_tmp_path;
open ls_bit64 as_ls_compile:(ls_bit64)src,(ls_bit64)srclen{
    ls_arena_init:67108864;
    Parser *p = parser_new:src,src_len:srclen,init_cap:256;
    parser_tokenize:p;
    ls_bit64 st1 = p.status;
    or (st1 != 0){
        ls_bit64 clf1 = "LSA: .ls 词法错误: ";
        ls_bit64 cnl1 = "\n";
        ls_plat_write:2, buf:clf1, n:21;
        ls_plat_write:2, buf:p.err_msg_ptr, n:p.err_msg_len;
        ls_plat_write:2, buf:cnl1, n:1;
        return 1;
    };
    parser_set_lsa_mode:1;
    ls_bit64 ast_id = parse_module:p;
    ls_bit64 st2 = p.status;
    or (st2 != 0){
        ls_bit64 csf1 = "LSA: .ls 语法错误: ";
        ls_bit64 cnl2 = "\n";
        ls_plat_write:2, buf:csf1, n:21;
        ls_plat_write:2, buf:p.err_msg_ptr, n:p.err_msg_len;
        ls_plat_write:2, buf:cnl2, n:1;
        return 1;
    };
    // ---- sema ----
    SymTab *sst = symtab_new:;
    Sema *sp = sema_new:sst;
    sema_set_contract_flags:sp,check:0,emit:0;
    sema_set_contract_strict:sp,strict:0;
    symtab_push_scope:sst;
    sp.cur_is_main = 1;
    sema_set_cur_module:sp,m:1000000;
    check_module_decls:sp,p:p,ast_id:ast_id;
    check_module_bodies:sp,p:p,ast_id:ast_id;
    ls_bit64 ne = sp.n_errors;
    or (ne > 0){
        ls_bit64 cse = "LSA: .ls 语义错误\n";
        ls_plat_write:2, buf:cse, n:19;
        return 2;
    };
    fold_module_consts:p,ast_id:ast_id;
    // ---- ir ----
    IrBuilder *ib = ir_builder_new:4096;
    ib.p = p;
    ib.st = symtab_new:;
    ls_bit64 mid = build_module:ib,ast_id:ast_id;
    ls_bit64 ist = ib.status;
    or (ist != 0){
        ls_bit64 cib = "LSA: .ls 构建 IR 失败\n";
        ls_plat_write:2, buf:cib, n:22;
        return 3;
    };
    // ---- codegen → 临时 .s 文件 ----
    ls_bit64 tpv = "/tmp/lsa_cg_$$.s";
    ls_bit64 tp2v = ls_alloc:64;
    ls_bit64 ti = 0;
    loop (; ; ; ;) {
        ls_bit64 c = ls_plat_load1:(tpv + ti);
        or (c == 0){ loopStop; };
        ls_plat_store1:(tp2v + ti), v:c;
        ti = ti + 1;
    };
    ls_plat_store1:(tp2v + ti), v:0;
    ls_bit64 ofd = ls_plat_open:tp2v, flags:0x601, mode:420;
    or (ofd + 1 == 0){
        ls_bit64 cms = "LSA: 无法创建临时 .s\n";
        ls_plat_write:2, buf:cms, n:24;
        return 4;
    };
    codegen_set_ctor_sentinel:0;
    Codegen *cg = ls_codegen_create:ofd,emit_comments:0;
    ls_codegen_all:cg,ib:ib;
    ls_plat_close:ofd;
    // ---- 读回 .s 文本 ----
    ls_bit64 rfd = ls_plat_open:tp2v, flags:0, mode:0;
    or (rfd + 1 == 0){
        ls_bit64 cmr = "LSA: 无法读回临时 .s\n";
        ls_plat_write:2, buf:cmr, n:26;
        return 5;
    };
    ls_plat_lseek:rfd, off:0, whence:2;
    ls_bit64 sz = ls_plat_lseek:rfd, off:0, whence:2;
    ls_plat_lseek:rfd, off:0, whence:0;
    ls_bit64 sbuf = ls_alloc:(sz + 16);
    ls_bit64 got = ls_plat_read:rfd, buf:sbuf, n:sz;
    ls_plat_close:rfd;
    // ---- 解码 .s 文本 → 机器码 ----
    asm_setup:;
    ls_bit64 rc = as_stext_run:sbuf,len:got;
    return rc;
}
