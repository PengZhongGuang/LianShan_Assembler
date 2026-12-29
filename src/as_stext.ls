// ============================================================
// as_stext.ls —— 「.s 文本 → as_decode 编码」：把编译器 codegen 产出的
//   AT&T 文本（内存里的字符串）逐行喂给 as_decode。
//
//   用途：.ls 直接入口里，普通函数走 sema→ir→codegen 出 .s 文本，
//         再用本模块解码成机器码（不经 clang）。
//
//   as_stext_run:(ls_bit64)buf,(ls_bit64)len
//     返回 0 成功 / 非 0 失败（asm_err_n 里已有错误记录）
// ============================================================
module as_stext;

import ls_platform;
import as_decode;
import as_reloc;
import as_enc;

open ls_bit64 st_is_ws:(ls_bit64)c{
    or (c == 32){ return 1; };
    or (c == 9){ return 1; };
    or (c == 13){ return 1; };
    return 0;
}

// 在 [p, e) 里找 token 末尾（空白 / '#' / e）
open ls_bit64 st_tok_end:(ls_bit64)p,(ls_bit64)e{
    ls_bit64 q = p;
    loop (; q < e ; ; ;) {
        ls_bit64 c = ls_plat_load1:q;
        ls_bit64 w = st_is_ws:c;
        or (w == 1){ return q; };
        or (c == 35){ return q; };
        q = q + 1;
    };
    return e;
}

open ls_bit64 st_skip_ws:(ls_bit64)p,(ls_bit64)e{
    ls_bit64 q = p;
    loop (; q < e ; ; ;) {
        ls_bit64 c = ls_plat_load1:q;
        ls_bit64 w = st_is_ws:c;
        or (w == 0){ return q; };
        q = q + 1;
    };
    return e;
}

// 比较 token 与字面量（大小写不敏感）
open ls_bit64 st_ieq:(ls_bit64)p,(ls_bit64)n,(ls_bit8 *)lit{
    ls_bit64 lp = lit;
    ls_bit64 i = 0;
    loop (; ; ; ;) {
        ls_bit64 b = ls_plat_load1:(lp + i);
        or (i >= n){
            or (b == 0){ return 1; };
            return 0;
        };
        or (b == 0){ return 0; };
        ls_bit64 a = ls_plat_load1:(p + i);
        or (a >= 65 && a <= 90){ a = a + 32; };
        or (b >= 65 && b <= 90){ b = b + 32; };
        or (a != b){ return 0; };
        i = i + 1;
    };
    return 0;
}

ls_bit64 st_opbuf;
open ls_bit64 st_setop:(ls_bit64)p,(ls_bit64)n{
    ls_bit64 i = 0;
    loop (; i < n ; ; ;) {
        ls_bit64 c = ls_plat_load1:(p + i);
        ls_plat_store1:(st_opbuf + i), v:c;
        i = i + 1;
    };
    ls_plat_store1:(st_opbuf + n), v:0;
    as_cur_op_set:st_opbuf,nl:n;
    return 0;
}
open ls_bit64 st_setop8:(ls_bit8 *)p,(ls_bit64)n{
    ls_bit64 pp = p;
    ls_bit64 i = 0;
    loop (; i < n ; ; ;) {
        ls_bit64 c = ls_plat_load1:(pp + i);
        ls_plat_store1:(st_opbuf + i), v:c;
        i = i + 1;
    };
    ls_plat_store1:(st_opbuf + n), v:0;
    as_cur_op_set:st_opbuf,nl:n;
    return 0;
}

ls_bit64 st_num;
open ls_bit64 st_parse_int:(ls_bit64)p,(ls_bit64)e{
    ls_bit64 q = p;
    ls_bit64 neg = 0;
    or (q < e){
        ls_bit64 c0 = ls_plat_load1:q;
        or (c0 == 45){ neg = 1; q = q + 1; };
    };
    // ★ 2026-12-24：支持 0x 十六进制前缀（C 版 codegen 发 `.fill 8, 1, 0x53`）
    ls_bit64 ishex = 0;
    or (q + 1 < e){
        ls_bit64 h0 = ls_plat_load1:q;
        ls_bit64 h1 = ls_plat_load1:(q + 1);
        or (h0 == 48 && (h1 == 120 || h1 == 88)){ ishex = 1; q = q + 2; };
    };
    ls_bit64 v = 0;
    ls_bit64 nd = 0;
    or (ishex == 1){
        loop (; q < e ; ; ;) {
            ls_bit64 chex = ls_plat_load1:q;
            ls_bit64 dv = 0;
            or (chex >= 48 && chex <= 57){ dv = chex - 48; };
            or (chex >= 97 && chex <= 102){ dv = chex - 87; };
            or (chex >= 65 && chex <= 70){ dv = chex - 55; };
            or (chex < 48 || (chex > 57 && chex < 65) || (chex > 70 && chex < 97) || chex > 102){ loopStop; };
            v = v * 16 + dv;
            nd = nd + 1;
            q = q + 1;
        };
        or (nd == 0){ return 0; };
        or (neg == 1){ v = 0 - v; };
        st_num = v;
        return 1;
    };
    loop (; q < e ; ; ;) {
        ls_bit64 c = ls_plat_load1:q;
        or (c < 48 || c > 57){ loopStop; };
        v = v * 10 + (c - 48);
        nd = nd + 1;
        q = q + 1;
    };
    or (nd == 0){ return 0; };
    or (neg == 1){ v = 0 - v; };
    st_num = v;
    return 1;
}

ls_bit64 st_strb;
ls_bit64 st_strl;
open ls_bit64 st_parse_str:(ls_bit64)p,(ls_bit64)e{
    ls_bit64 q = p + 1;
    ls_bit64 n = 0;
    loop (; q < e ; ; ;) {
        ls_bit64 c = ls_plat_load1:q;
        or (c == 34){ loopStop; };
        or (c == 92){
            q = q + 1;
            or (q >= e){ loopStop; };
            ls_bit64 d = ls_plat_load1:q;
            ls_bit64 out = d;
            or (d == 110){ out = 10; };
            or (d == 116){ out = 9; };
            or (d == 114){ out = 13; };
            or (d == 48){ out = 0; };
            ls_plat_store1:(st_strb + n), v:out;
            n = n + 1;
            q = q + 1;
        };
        or (c != 92){
            ls_plat_store1:(st_strb + n), v:c;
            n = n + 1;
            q = q + 1;
        };
    };
    st_strl = n;
    return 1;
}

// 节名映射
open ls_bit64 st_sect_id:(ls_bit64)nm,(ls_bit64)nl{
    ls_bit64 eq = st_ieq:nm,nl,"__text";
    or (eq == 1){ return SECT_TEXT; };
    eq = st_ieq:nm,nl,"__cstring";
    or (eq == 1){ return SECT_CSTR; };
    eq = st_ieq:nm,nl,"__const";
    or (eq == 1){ return SECT_CONST; };
    eq = st_ieq:nm,nl,"__data";
    or (eq == 1){ return SECT_DATA; };
    eq = st_ieq:nm,nl,"__bss";
    or (eq == 1){ return SECT_BSS; };
    eq = st_ieq:nm,nl,"__proof";
    or (eq == 1){ return SECT_PROOF; };
    eq = st_ieq:nm,nl,"__lsfinger";
    or (eq == 1){ return SECT_FINGER; };
    // ★ 2026-12-21：__lsgdata（模块级全局数据）
    eq = st_ieq:nm,nl,"__lsgdata";
    or (eq == 1){ return SECT_GDATA; };
    // ★ 2026-12-21：__ls_ctor（模块构造器表）
    eq = st_ieq:nm,nl,"__ls_ctor";
    or (eq == 1){ return SECT_CTOR; };
    return 0 - 1;
}

// ---- 指令伪指令各有独立小函数（early-return 风格）----
open ls_bit64 st_dir_section:(ls_bit64)a1,(ls_bit64)le{
    ls_bit64 ce = st_tok_end:a1,le:le;
    ls_bit64 comma = a1;
    loop (; comma < ce ; ; ;) {
        ls_bit64 cc = ls_plat_load1:comma;
        or (cc == 44){ loopStop; };
        comma = comma + 1;
    };
    ls_bit64 sp = a1;
    or (comma < ce){ sp = comma + 1; };
    // ★ 2026-12-20：__TEXT,__cstring,cstring_literals → 第 3 个逗号后的属性词不算节名
    ls_bit64 ce2 = ce;
    ls_bit64 c2 = sp;
    loop (; c2 < ce ; ; ;) {
        ls_bit64 cc2 = ls_plat_load1:c2;
        or (cc2 == 44){ ce2 = c2; loopStop; };
        c2 = c2 + 1;
    };
    ls_bit64 sn = ce2 - sp;
    ls_bit64 sid = st_sect_id:sp,sn:sn;
    or (sid + 1 == 0){ return 0 - 1; };   // 未知节
    as_sect_set:sid;
    return 0;
}

open ls_bit64 st_dir_globl:(ls_bit64)a1,(ls_bit64)le{
    ls_bit64 ne = st_tok_end:a1,le:le;
    ls_bit64 nl = ne - a1;
    seta_sym2:a1,slen:nl;
    st_setop8:"globl",n:5;
    dispatch_dir:0;
    return 0;
}

open ls_bit64 st_dir_p2align:(ls_bit64)a1,(ls_bit64)le{
    ls_bit64 ne = st_tok_end:a1,le:le;
    st_parse_int:a1,e:ne;
    ls_bit64 vv = st_num;
    seta_imm:vv;
    st_setop8:"p2align",n:7;
    dispatch_dir:0;
    return 0;
}

open ls_bit64 st_dir_int:(ls_bit64)q,(ls_bit64)dn,(ls_bit64)a1,(ls_bit64)le{
    clear_ab:;
    ls_bit64 ne = st_tok_end:a1,le:le;
    ls_bit64 nn = ne - a1;
    or (nn == 0){ return 0; };
    ls_bit64 c0 = ls_plat_load1:a1;
    ls_bit64 isnum = 0;
    or (c0 == 45){ isnum = 1; };
    or (c0 >= 48 && c0 <= 57){ isnum = 1; };
    or (isnum == 1){
        st_parse_int:a1,e:ne;
        ls_bit64 v1 = st_num;
        seta_imm:v1;
    };
    or (isnum == 0){
        seta_sym2:a1,slen:nn;
    };
    st_setop:q,n:dn;
    dispatch_dir:0;
    return 0;
}

open ls_bit64 st_dir_str:(ls_bit64)q,(ls_bit64)dn,(ls_bit64)a1,(ls_bit64)le{
    clear_ab:;
    st_parse_str:a1,e:le;
    seta_sym2:st_strb,slen:st_strl;
    st_setop:q,n:dn;
    dispatch_dir:0;
    return 0;
}

// 处理一行里的伪指令（q 指向 '.'，dn 长度）
//   返回 1 = 该节被跳过（skip_mode 置 1 或 0 由 st_skip_mode 管）
ls_bit64 st_skip_mode;
open ls_bit64 st_dir:(ls_bit64)q,(ls_bit64)dn,(ls_bit64)a1,(ls_bit64)le{
    or (st_skip_mode == 1){
        ls_bit64 sk_sec = st_ieq:q,dn,"section";
        ls_bit64 sk_txt = st_ieq:q,dn,"text";
        or (sk_sec == 0 && sk_txt == 0){ return 0; };
    };
    // ★ 2026-12-20：局部标签 .L_xxx:（codegen 产出的 .L_main_1: 这类）
    //   以 '.' 开头的行，token 末尾是 ':' → 走 label 伪指令
    or (dn > 1){
        ls_bit64 lc_end = ls_plat_load1:(q + dn - 1);
        or (lc_end == 58){
            // 名字含前导 '.'（q 已跳过点 → 传 q-1，长度 dn：去冒号补回点）
            ls_bit64 qd = q - 1;
            seta_sym2:qd, slen:dn;
            st_setop8:"label", n:5;
            dispatch_dir:0;
            return 0;
        };
    };
    ls_bit64 h1 = st_ieq:q,dn,"text";
    or (h1 == 1){
        st_skip_mode = 0;
        as_sect_set:SECT_TEXT;
        return 0;
    };
    ls_bit64 h2 = st_ieq:q,dn,"section";
    or (h2 == 1){
        ls_bit64 rc = st_dir_section:a1,le:le;
        or (rc + 1 != 0){ st_skip_mode = 0; };
        or (rc + 1 == 0){ st_skip_mode = 1; };
        return 0;
    };
    ls_bit64 h3 = st_ieq:q,dn,"globl";
    or (h3 == 1){ st_dir_globl:a1,le:le; return 0; };
    ls_bit64 h4 = st_ieq:q,dn,"private_extern";
    or (h4 == 1){ st_dir_globl:a1,le:le; return 0; };
    ls_bit64 h5 = st_ieq:q,dn,"p2align";
    or (h5 == 1){ st_dir_p2align:a1,le:le; return 0; };
    ls_bit64 h6 = st_ieq:q,dn,"byte";
    or (h6 == 1){ st_dir_int:q,dn:dn,a1:a1,le:le; return 0; };
    ls_bit64 h7 = st_ieq:q,dn,"short";
    or (h7 == 1){ st_dir_int:q,dn:dn,a1:a1,le:le; return 0; };
    ls_bit64 h8 = st_ieq:q,dn,"long";
    or (h8 == 1){ st_dir_int:q,dn:dn,a1:a1,le:le; return 0; };
    ls_bit64 h9 = st_ieq:q,dn,"quad";
    or (h9 == 1){ st_dir_int:q,dn:dn,a1:a1,le:le; return 0; };
    ls_bit64 h10 = st_ieq:q,dn,"zero";
    or (h10 == 1){ st_dir_int:q,dn:dn,a1:a1,le:le; return 0; };
    ls_bit64 h11 = st_ieq:q,dn,"ascii";
    or (h11 == 1){ st_dir_str:q,dn:dn,a1:a1,le:le; return 0; };
    ls_bit64 h12 = st_ieq:q,dn,"asciz";
    or (h12 == 1){ st_dir_str:q,dn:dn,a1:a1,le:le; return 0; };
    // ★ 2026-12-24：.no_dead_strip <sym> —— linker 提示（保留符号），LSA 无 linker → 忽略
    ls_bit64 h13 = st_ieq:q,dn,"no_dead_strip";
    or (h13 == 1){ return 0; };
    // ★ 2026-12-24：.org <off> —— 段内偏移定位（C 版 codegen 的 __lsgdata 段用）
    ls_bit64 h14 = st_ieq:q,dn,"org";
    or (h14 == 1){ st_dir_org:a1,le:le; return 0; };
    // ★ 2026-12-24：.fill <n>, <size>, <val>（C 版发 .fill 8, 1, 0x53）
    ls_bit64 h15 = st_ieq:q,dn,"fill";
    or (h15 == 1){ st_dir_fill:a1,le:le; return 0; };
    // 其它：交给 dispatch_dir（会报 unknown directive）
    st_setop:q,n:dn;
    dispatch_dir:0;
    return 0;
}

// ★ 2026-12-24：.org <off> → 段内偏移设到 off（不足补零）
open ls_bit64 st_dir_org:(ls_bit64)a1,(ls_bit64)le{
    clear_ab:;
    ls_bit64 ne = st_tok_end:a1,le:le;
    st_parse_int:a1,e:ne;
    ls_bit64 vv = st_num;
    seta_imm:vv;
    st_setop8:"org",n:3;
    dispatch_dir:0;
    return 0;
}

// ★ 2026-12-24：.fill <n>, <size>, <val> → 填 n 个 size 字节的 val
//   （C 版 codegen 只用 size=1 的形式：.fill 8, 1, 0x53）
open ls_bit64 st_dir_fill:(ls_bit64)a1,(ls_bit64)le{
    clear_ab:;
    // 第 1 个参数：n
    ls_bit64 ne1 = st_tok_end:a1,le:le;
    st_parse_int:a1,e:ne1;
    ls_bit64 vn = st_num;
    // 找第 2 个逗号
    ls_bit64 k = ne1;
    loop (; k < le ; ; ;) {
        ls_bit64 ck = ls_plat_load1:k;
        or (ck == 32 || ck == 9){ k = k + 1; };
        or (ck != 32 && ck != 9){ loopStop; };
    };
    ls_bit64 vs = 1;
    or (k < le){
        ls_bit64 ck1 = ls_plat_load1:k;
        or (ck1 == 44){
            k = k + 1;
            loop (; k < le ; ; ;) {
                ls_bit64 ck2 = ls_plat_load1:k;
                or (ck2 == 32 || ck2 == 9){ k = k + 1; };
                or (ck2 != 32 && ck2 != 9){ loopStop; };
            };
            ls_bit64 ne2 = st_tok_end:k,le:le;
            st_parse_int:k,e:ne2;
            vs = st_num;
            k = ne2;
        };
    };
    // 找第 3 个参数（value）
    ls_bit64 vv = 0;
    loop (; k < le ; ; ;) {
        ls_bit64 ck3 = ls_plat_load1:k;
        or (ck3 == 32 || ck3 == 9){ k = k + 1; };
        or (ck3 != 32 && ck3 != 9){ loopStop; };
    };
    or (k < le){
        ls_bit64 ck4 = ls_plat_load1:k;
        or (ck4 == 44){
            k = k + 1;
            loop (; k < le ; ; ;) {
                ls_bit64 ck5 = ls_plat_load1:k;
                or (ck5 == 32 || ck5 == 9){ k = k + 1; };
                or (ck5 != 32 && ck5 != 9){ loopStop; };
            };
            ls_bit64 ne3 = st_tok_end:k,le:le;
            st_parse_int:k,e:ne3;
            vv = st_num;
        };
    };
    // ★ 2026-12-24：只有 a/b 两格 → a_imm = 总字节数(vn*vs)，b_imm = 填充值(vv)
    seta_imm:(vn * vs);
    setb_imm:vv;
    st_setop8:"fill",n:4;
    dispatch_dir:0;
    return 0;
}

// 一行（已去首空）：标签 or 指令
open ls_bit64 st_line:(ls_bit64)q,(ls_bit64)le{
    ls_bit64 te = st_tok_end:q,le:le;
    ls_bit64 islbl = 0;
    or (te > q){
        ls_bit64 cend = ls_plat_load1:(te - 1);
        or (cend == 58){ islbl = 1; };
    };
    or (islbl == 1){
        ls_bit64 nl = te - 1 - q;
        seta_sym2:q,slen:nl;
        st_setop8:"label",n:5;
        dispatch_dir:0;
        return 0;
    };
    // 指令行：把行尾注释 # 之前的部分作为 raw text
    ls_bit64 sl = le - q;
    as_raw_set:q,l:sl;
    as_kind_raw_set:1;
    dispatch_raw:0;
    return 0;
}

// ============================================================
open ls_bit64 as_stext_run:(ls_bit64)buf,(ls_bit64)len{
    st_strb = ls_alloc:65536;
    st_opbuf = ls_alloc:256;
    st_skip_mode = 0;
    ls_bit64 p = buf;
    ls_bit64 e = buf + len;
    loop (; p < e ; ; ;) {
        ls_bit64 ls = p;
        loop (; p < e ; ; ;) {
            ls_bit64 c = ls_plat_load1:p;
            or (c == 10){ loopStop; };
            p = p + 1;
        };
        ls_bit64 le = p;
        or (p < e){ p = p + 1; };
        or (le > ls){
            ls_bit64 t = ls_plat_load1:(le - 1);
            or (t == 13){ le = le - 1; };
        };
        ls_bit64 q = st_skip_ws:ls,le:le;
        or (q < le){
            ls_bit64 c0 = ls_plat_load1:q;
            or (c0 == 46){
                ls_bit64 de = st_tok_end:q,le:le;
                ls_bit64 q2 = q + 1;
                ls_bit64 dn = de - q2;
                ls_bit64 a1 = st_skip_ws:de,le:le;
                st_dir:q2,dn:dn,a1:a1,le:le;
            };
            or (c0 != 46){
                or (c0 != 35){
                    or (st_skip_mode == 0){
                        st_line:q,le:le;
                    };
                };
            };
        };
    };
    return 0;
}
