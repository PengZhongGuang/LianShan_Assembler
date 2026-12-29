// ============================================================
// as_lsa.ls —— 管道路线：连山汇编源码（连山语法，无 FALSE_FUNC_ 前缀）
//   → lexer/parser → AST → as_lower_block（AsInst 数组）→ as_decode 的
//   dispatch_op / dispatch_raw 编码 → macho。
//
//   定案见 docs/开发文档_连山汇编器管道方案.md：
//     D：普通连山函数名，无前缀
//     G：一条 助记符:a:.., b:..; 直接编机器码
//     I：函数体内「函数名 + 传参」= 指令
//     J：符号名 _<module>_<func> / _main
//     K：指纹 __TEXT,__lsfinger（FNV-1a 64）
// ============================================================
module as_lsa;

import ls_platform;
import lexer;
import parser;
import ast_def;
import as_lower;
import as_decode;
import as_reloc;
import as_enc;
import as_reg;

// ★ 2026-12-23（定案 K）：.lsa 文本里每个函数前面有一行 `// @hash <十进制>`
//   （编译器 as_emit_lsa 写；body_hash = 该函数 FNV-1a 64）
//   as_lsa_compile 开头扫一遍原文 → 数组；lsa_emit_fn 每编一个函数取下一个 → fp_add。
ls_bit64 g_lsa_hash_arr;
ls_bit64 g_lsa_hash_n;
ls_bit64 g_lsa_hash_i;

ls_bit64 lsa_scan_hashes:(ls_bit64)src,(ls_bit64)srclen{
    g_lsa_hash_n = 0;
    g_lsa_hash_i = 0;
    g_lsa_hash_arr = ls_alloc:8192;
    ls_bit64 cap = 1024;
    ls_bit64 i = 0;
    loop (; i + 8 < srclen ; i = i + 1 ;) {
        // 找 "// @hash "
        ls_bit64 c0 = ls_plat_load1:(src + i);
        or (c0 == 47) {
            ls_bit64 c1 = ls_plat_load1:(src + i + 1);
            or (c1 == 47) {
                ls_bit64 c2 = ls_plat_load1:(src + i + 2);
                or (c2 == 32) {
                    ls_bit64 c3 = ls_plat_load1:(src + i + 3);
                    or (c3 == 64) {
                        // "@hash " 剩下 5 字节
                        ls_bit64 c4 = ls_plat_load1:(src + i + 4);
                        ls_bit64 c5 = ls_plat_load1:(src + i + 5);
                        ls_bit64 c6 = ls_plat_load1:(src + i + 6);
                        ls_bit64 c7 = ls_plat_load1:(src + i + 7);
                        or (c4 == 104 && c5 == 97 && c6 == 115 && c7 == 104) {
                            // 读数字（到行尾/空白/非数字）
                            // `// @hash ` 共 9 字节（到 ' ' 之后）→ 数字从 i+9 起
                            ls_bit64 v = 0;
                            ls_bit64 j = i + 9;
                            loop (; j < srclen ; j = j + 1 ;) {
                                ls_bit64 cj = ls_plat_load1:(src + j);
                                or (cj >= 48 && cj <= 57) {
                                    v = v * 10 + (cj - 48);
                                } or (1) {
                                    j = srclen;
                                };
                            };
                            or (g_lsa_hash_n < cap) {
                                ls_plat_store64:(g_lsa_hash_arr + g_lsa_hash_n * 8), v:v;
                                g_lsa_hash_n = g_lsa_hash_n + 1;
                            };
                            i = j;
                        };
                    };
                };
            };
        };
    };
    return 0;
}

open ls_bit64 lsa_w:(ls_bit8 *)s{
    ls_bit64 sp = s;
    ls_bit64 ln = ls_plat_strlen:sp;
    ls_plat_write:2, buf:sp, n:ln;
    return 0;
}


// 把 AsInst 数组的一条指令送进 as_decode 的编码器
open ls_bit64 lsa_emit_inst:(ls_bit64)ins{
    ls_bit64 kind = ls_plat_load64:ins;
    ls_bit64 optr = ls_plat_load64:(ins + 8);
    ls_bit64 olen = ls_plat_load64:(ins + 16);
    or (kind == 2) {
        as_raw_set:optr, l:olen;
        as_kind_raw_set:1;
        dispatch_raw:0;
        return 0;
    };
    as_cur_op_set:optr, l:olen;
    as_kind_dir_set:kind;
    ls_bit64 na = ls_plat_load64:(ins + 24);
    clear_ab:;
    clear_ow:;
    ls_bit64 k = 0;
    loop (; k < na ; k = k + 1 ;0;) {
        ls_bit64 op = ins + ((6 + k * 10) * 8);
        lsa_set_operand:op, slot:k;
    };
    // ★ 2026-12-26：区分 dir(伪指令) / inst(指令) —— 原来无条件走 dispatch_op 会报 unknown mnemonic
    ls_bit64 rc = 0;
    or (kind == 1) {
        rc = dispatch_dir:na;
    } or (1) {
        rc = dispatch_op:na;
    };
    return rc;
}

// 编码一个函数（AST 节点 fn）
open ls_bit64 lsa_emit_fn:(Parser *)p,(ls_bit64)fn{
    ls_bit64 np = get_ast_name_ptr:p,id:fn;
    ls_bit64 nl = get_ast_name_len:p,id:fn;
    as_fn_set:np,nl:nl,exp:1;
    // ★ 2026-12-23（定案 K）：从原文 `// @hash N` 表里按顺序取本函数的 body_hash
    or (g_lsa_hash_i < g_lsa_hash_n) {
        ls_bit64 hv = ls_plat_load64:(g_lsa_hash_arr + g_lsa_hash_i * 8);
        as_fn_hash_set:hv;
        g_lsa_hash_i = g_lsa_hash_i + 1;
    } or (1) {
        as_fn_hash_set:0;
    };
    as_sect_set:SECT_TEXT;
    fn_define_symbol:;
    fn_record_fp:;

    ls_bit64 body = get_ast_child2:p,id:fn;
    or (body == 0){ return 0; };
    ls_bit64 ob = ls_alloc:16;
    ls_bit64 lr = as_lower_block:p,ast_id:fn,out_buf:ob;
    or (lr != 0){
        lsa_w:"LSA: 汇编函数体不合法: ";
        ls_plat_write:2, buf:np, n:nl;
        lsa_w:"\n";
        return 0 - 1;
    };
    ls_bit64 prog = ls_plat_load64:ob;
    ls_bit64 cnt = ls_plat_load64:(ob + 8);
    ls_bit64 i = 0;
    loop (; i < cnt ; i = i + 1 ;0;) {
        ls_bit64 tlen = sec_len_g:SECT_TEXT;
        ls_bit64 need = tlen + 128;
        ls_bit64 cap = sec_cap_g:SECT_TEXT;
        or (need > cap){
            ls_bit64 oldbase = sec_buf_g:SECT_TEXT;
            ls_bit64 off = (enc_pos:) - oldbase;
            sec_grow:SECT_TEXT, need:need;
            ls_bit64 nb2 = sec_buf_g:SECT_TEXT;
            enc_rebase:nb2, off:off;
        };
        ls_bit64 ins = prog + i * 368;
        lsa_emit_inst:ins;
        // ★ 2026-12-26：数据伪指令（quad/ascii…）在 text 段走 sec_byte 写 sec_buf+sec_len，
        //   不推 g_op → 以 sec_len 为准（取大者）同步
        ls_bit64 wp = enc_pos:;
        ls_bit64 tb2 = sec_buf_g:SECT_TEXT;
        ls_bit64 wpoff = wp - tb2;
        ls_bit64 tl2 = sec_len_g:SECT_TEXT;
        or (tl2 > wpoff){ wpoff = tl2; };
        ls_bit64 wpx = tb2 + wpoff;
        sec_sync_text:wpx;
        enc_rebase:newbase:tb2, off:wpoff;
    };
    return 0;
}

// 入口：喂连山汇编源码文本（src, srclen）
//   返回 0=成功 / 1=失败
open ls_bit64 as_lsa_compile:(ls_bit64)src,(ls_bit64)srclen{
    Parser *p = parser_new:src,src_len:srclen,init_cap:256;
    parser_tokenize:p;
    ls_bit64 st1 = p.status;
    or (st1 != 0){
        lsa_w:"LSA: .lsa 词法错误: ";
        ls_plat_write:2, buf:p.err_msg_ptr, n:p.err_msg_len;
        lsa_w:"\n";
        return 1;
    };
    parser_set_lsa_mode:1;
    ls_bit64 mid = parse_module:p;
    ls_bit64 st2 = p.status;
    or (st2 != 0){
        lsa_w:"LSA: .lsa 语法错误: ";
        ls_plat_write:2, buf:p.err_msg_ptr, n:p.err_msg_len;
        lsa_w:"\n";
        return 1;
    };
    asm_setup:;
    as_data_keep_text_set:1;
    fp_reset:;
    lsa_scan_hashes:src,srclen:srclen;
    ls_bit64 modp = get_ast_name_ptr:p,id:mid;
    ls_bit64 modl = get_ast_name_len:p,id:mid;
    as_module_set:modp, nl:modl;
    ls_bit64 nf = ast_child_count:p,id:mid;
    ls_bit64 fi = 0;
    loop (; fi < nf ; ; ;) {
        ls_bit64 fn = ast_child:p,id:mid,i:fi;
        ls_bit64 fk = get_ast_kind:p,id:fn;
        or (fk == AST_FUNC_DECL){
            ls_bit64 rc1 = lsa_emit_fn:p,fn:fn;
            or (rc1 != 0){ return 1; };
        };
        fi = fi + 1;
    };
    fp_emit:;
    return 0;
}
