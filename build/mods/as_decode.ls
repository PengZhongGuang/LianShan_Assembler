module as_decode;
import ls_platform;

// ============================================================
// JSON → 指令解码分派
//   解析操作数对象时，按字段逐个收集到「pending」变量，
//   在对象 '}' 收尾时一次性定型到 as_enc 的 A/B 槽。
//   操作数类型：reg / imm / sym / mem / none
// ============================================================

import as_json;
import as_reg;
import as_enc;
import as_reloc;

// ★ 2026-12-17（S6/T2）：错误消息输出走平台层（fd 2）


// pending 字段（模块级，as_decode 内可见）
ls_bit64 pk_kind;   // 0=unknown 1=reg 2=imm 3=sym 4=mem 5=none
ls_bit64 pk_name;   // 字符串 ptr（ls_bit64 地址）
ls_bit64 pk_namelen;
ls_bit64 pk_imm;
ls_bit64 pk_base;   // -1 无
ls_bit64 pk_index;  // -1 无
ls_bit64 pk_scale;
ls_bit64 pk_disp;
ls_bit64 pk_is_mem;

// ★ 2026-12-17（S6/T2）：解码期错误计数。>0 表示有未识别/非法指令，主流程据此失败退出。
ls_bit64 g_err_n;

open ls_bit64 asm_err_n:(){ return g_err_n; }
open ls_bit64 asm_err_reset:(){ g_err_n = 0; g_err_nl = ls_alloc:8; return 0; }

// 写一条错误消息到 fd 2。msg 为 NUL 结尾串；name/namelen 为出错对象（可 0）。
ls_bit64 g_err_nl;   // 换行字节的静态缓冲（ls_plat_write 要 buf 指针）

ls_bit64 g_err_mute;   // ★ 2026-12-20：1=只计数不打印（raw 后缀回退探测用）

open ls_bit64 asm_err:(ls_bit8 *)msg,(ls_bit64)nm,(ls_bit64)nmlen{
    or (g_err_mute == 1){
        g_err_n = g_err_n + 1;
        return 0;
    };
    ls_bit64 mp = msg;
    ls_bit64 ml = ls_plat_strlen:mp;
    ls_plat_write:2, buf:mp, n:ml;
    or (nm != 0){
        or (nmlen > 0){ ls_plat_write:2, buf:nm, n:nmlen; };
    };
    ls_plat_store1:g_err_nl, v:10;
    ls_plat_write:2, buf:g_err_nl, n:1;
    g_err_n = g_err_n + 1;
    return 0;
}

open ls_bit64 pend_reset:(){
    pk_kind = 0; pk_name = 0; pk_namelen = 0; pk_imm = 0; pk_base = NO_REG; pk_index = NO_REG;
    pk_scale = 1; pk_disp = 0; pk_is_mem = 0;
    return 0;
}

// 字符串比较（key vs 字面量），返回 1/0
open ls_bit64 kstr:(ls_bit64)a,(ls_bit64)alen,(ls_bit8 *)lit{
    ls_bit64 lp = lit;
    ls_bit64 i = 0;
    loop (; ; ; ;) {
        ls_bit64 lc = ls_plat_load1:(lp + i);
        or (lc == 0){
            or (i == alen){ return 1; };
            return 0;
        };
        or (i >= alen){ return 0; };
        ls_bit64 ac = ls_plat_load1:(a + i);
        or (ac != lc){ return 0; };
        i = i + 1;
    };
    return 0;
}

// 解析操作数对象到 pending，slot：0=A 1=B
open ls_bit64 decode_operand:(ls_bit64)slot{
    pend_reset:;
    ls_bit64 rc = js_expect:123;     // '{'
    or (rc < 0){ return 0 - 1; };
    loop (; ; ; ;) {
        js_skip_ws:;
        ls_bit64 c = js_peek:;
        or (c == 125){ js_expect:125; commit_operand:slot; return 0; };
        or (c == 44){ js_expect:44; };
        ls_bit64 c2 = js_peek:;
        or (c2 != 44 && c2 != 125){
            ls_bit64 rcs = js_string:;
            ls_bit64 fs = is_fail:rcs;
            or (fs == 1){ return 0 - 1; };
            ls_bit64 key = js_get_str_ptr:;
            ls_bit64 klen = js_get_str_len:;
            js_expect:58;
            opfield:key,klen:klen;
        };
    };
    return 0;
}

open ls_bit64 opfield:(ls_bit64)key,(ls_bit64)klen{
    ls_bit64 k1 = kstr:key,klen:klen,lit:"kind";
    or (k1 == 1){
        js_string:;
        ls_bit64 v = js_get_str_ptr:;
        ls_bit64 vl = js_get_str_len:;
        set_kindstr:v,vl:vl;
        return 0;
    };
    ls_bit64 k2 = kstr:key,klen:klen,lit:"name";
    or (k2 == 1){ js_string:; pk_name = js_get_str_ptr:; pk_namelen = js_get_str_len:; return 0; };
    ls_bit64 k3 = kstr:key,klen:klen,lit:"value";
    or (k3 == 1){ js_int:; pk_imm = js_get_int:; return 0; };
    ls_bit64 k4 = kstr:key,klen:klen,lit:"base";
    or (k4 == 1){ pk_base = read_regnul:; pk_is_mem = 1; return 0; };
    ls_bit64 k5 = kstr:key,klen:klen,lit:"index";
    or (k5 == 1){ pk_index = read_regnul:; pk_is_mem = 1; return 0; };
    ls_bit64 k6 = kstr:key,klen:klen,lit:"scale";
    or (k6 == 1){ js_int:; pk_scale = js_get_int:; return 0; };
    ls_bit64 k7 = kstr:key,klen:klen,lit:"disp";
    or (k7 == 1){ js_int:; pk_disp = js_get_int:; return 0; };
    ls_bit64 k8 = kstr:key,klen:klen,lit:"rip";
    or (k8 == 1){
        // ★ 2026-12-20：rip 的 sym 名要留下来（lea sym(%rip) 走 OK_SYM）
        js_string:;
        pk_name = js_get_str_ptr:; pk_namelen = js_get_str_len:;
        pk_is_mem = 1; pk_kind = 3;
        return 0;
    };
    js_skip_value:;
    return 0;
}

open ls_bit64 set_kindstr:(ls_bit64)v,(ls_bit64)vl{
    or (kstr:v,klen:vl,lit:"reg"){ pk_kind = 1; return 0; };
    or (kstr:v,klen:vl,lit:"imm"){ pk_kind = 2; return 0; };
    or (kstr:v,klen:vl,lit:"sym"){ pk_kind = 3; return 0; };
    or (kstr:v,klen:vl,lit:"mem"){ pk_kind = 4; return 0; };
    or (kstr:v,klen:vl,lit:"none"){ pk_kind = 5; return 0; };
    pk_kind = 0;
    return 0;
}

// 读寄存器名或 null；null 返回 NO_REG，否则查表返回编号
open ls_bit64 read_regnul:(){
    js_skip_ws:;
    ls_bit64 c = js_peek:;
    or (c == 110){ js_skip_value:; return NO_REG; };   // 'n'=null
    js_string:;
    ls_bit64 nm = js_get_str_ptr:;
    reg_lookup64:nm;
    ls_bit64 ok = reg_last_ok:;
    or (ok == 0){ return NO_REG; };
    return reg_last_num:;
}

// 定型 pending 到 A/B
open ls_bit64 commit_operand:(ls_bit64)slot{
    or (pk_kind == 1){
        // reg：用 name 查表
        reg_lookup64:pk_name;
        or (slot == 0){ seta_reg:; }
        or (slot == 1){ setb_reg:; };
        return 0;
    };
    or (pk_kind == 2){
        or (slot == 0){ seta_imm:pk_imm; }
        or (slot == 1){ setb_imm:pk_imm; };
        return 0;
    };
    or (pk_kind == 3){
        or (slot == 0){ seta_sym2:pk_name, slen:pk_namelen; }
        or (slot == 1){ setb_sym2:pk_name, slen:pk_namelen; };
        return 0;
    };
    or (pk_kind == 4 || pk_is_mem == 1){
        or (slot == 0){ seta_mem:pk_base,pk_index:pk_index,pk_scale:pk_scale,pk_disp:pk_disp; }
        or (slot == 1){ setb_mem:pk_base,pk_index:pk_index,pk_scale:pk_scale,pk_disp:pk_disp; };
        return 0;
    };
    return 0;
}

// ============================================================
// 指令分派：一个 inst 对象 → 编码
//   读 op（助记符）+ args（操作数数组），调对应 enc_*
//   args[0] → A，args[1] → B
// ============================================================
ls_bit64 g_cur_op;   // 当前指令助记符 ptr
ls_bit64 g_cur_oplen;   // ★ 2026-12-17（S6）当前助记符长度（报错用）
ls_bit64 g_cur_kind_dir;   // 1=伪指令(dir) 0=指令(inst)
ls_bit64 g_cur_kind_raw;   // ★ 2026-12-20：1=反引号原样文本(raw)
ls_bit64 g_raw_text;       // ★ 2026-12-20：raw 的 text 字段 ptr
ls_bit64 g_raw_textlen;    // ★ 2026-12-20：raw 的 text 字段长度

// 把当前游标处的 inst 对象编码。假设 as_enc 已 enc_reset。
open ls_bit64 decode_inst:(){
    ls_bit64 rc = js_expect:123;   // '{'
    or (rc < 0){ return 0 - 1; };
    g_cur_op = 0; g_cur_oplen = 0; clear_ow:;
    clear_ab:;                       // ★ 2026-12-17：清 a/b，防单操作数指令残留上条 b_kind
    g_cur_kind_dir = 0;
    g_cur_kind_raw = 0;
    g_raw_text = 0; g_raw_textlen = 0;
    ls_bit64 nargs = 0;
    loop (; ; ; ;) {
        js_skip_ws:;
        ls_bit64 c = js_peek:;
        or (c == 0){ return 0 - 1; };   // ★ 2026-12-20：输入到头 → 截断，退出
        or (c == 125){ js_expect:125; loopStop; };
        or (c == 44){ js_expect:44; };
        ls_bit64 c2 = js_peek:;
        or (c2 != 44 && c2 != 125){
            js_string:;
            ls_bit64 key = js_get_str_ptr:;
            ls_bit64 klen = js_get_str_len:;
            js_expect:58;
            ls_bit64 kop = kstr:key,klen:klen,lit:"op";
            or (kop == 1){ js_string:; g_cur_op = js_get_str_ptr:; g_cur_oplen = js_get_str_len:; };
            ls_bit64 kkind = kstr:key,klen:klen,lit:"kind";
            or (kkind == 1){ js_string:; ls_bit64 kv=js_get_str_ptr:; ls_bit64 kl=js_get_str_len:; ls_bit64 isdir=kstr:kv,klen:kl,lit:"dir"; or (isdir==1){ g_cur_kind_dir=1; }; ls_bit64 israw=kstr:kv,klen:kl,lit:"raw"; or (israw==1){ g_cur_kind_raw=1; }; };
            // ★ 2026-12-20：kind:"raw" 的 text 字段（原样汇编文本）
            ls_bit64 ktext = kstr:key,klen:klen,lit:"text";
            or (ktext == 1){ js_string:; g_raw_text = js_get_str_ptr:; g_raw_textlen = js_get_str_len:; };
            ls_bit64 kargs = kstr:key,klen:klen,lit:"args";
            or (kargs == 1){
                // '[' 操作数数组
                js_expect:91;
                loop (; ; ; ;) {
                    js_skip_ws:;
                    ls_bit64 d = js_peek:;
                    or (d == 93){ js_expect:93; loopStop; };
                    or (d == 44){ js_expect:44; };
                    ls_bit64 d2 = js_peek:;
                    or (d2 != 44 && d2 != 93){
                        decode_operand:nargs;
                        nargs = nargs + 1;
                    };
                };
            };
            ls_bit64 kskip = kstr:key,klen:klen,lit:"args";
            ls_bit64 kkind2 = kstr:key,klen:klen,lit:"kind";
            ls_bit64 ktext2 = kstr:key,klen:klen,lit:"text";
            or (kop != 1 && kskip != 1 && kkind2 != 1 && ktext2 != 1){ js_skip_value:; };
        };
    };
    or (g_cur_kind_raw == 1){ return dispatch_raw:nargs; };
    or (g_cur_kind_dir == 1){ return dispatch_dir:nargs; };
    return dispatch_op:nargs;
}

// 按助记符分派（大小写不敏感 kstr_eq）
open ls_bit64 mm:(ls_bit8 *)lit{
    ls_bit64 lp = lit;
    ls_bit64 op = g_cur_op;
    ls_bit64 lon = kstr:op,nlen:g_cur_oplen,lit:lit;
    return lon;
}

open ls_bit64 do_imul:(ls_bit64)nargs{
    ls_bit64 ak = a_kind_g:;
    ls_bit64 bk = b_kind_g:;
    or (ak == OK_REG && bk == OK_REG){ enc_imul_rr:; return 0; };
    // 1 操作数形态 imul r（dst=a）
    or (ak == OK_REG && bk == OK_NONE){ enc_grp3_r:5; return 0; };
    // ★ 2026-12-18：mem 形态
    or (ak == OK_MEM && bk == OK_REG){ enc_imul_rm:; return 0; };
    or (ak == OK_MEM && bk == OK_NONE){ enc_grp3_m:5; return 0; };
    // ★ 2026-12-19：imm,reg 形态（imulq $5, %rax → 6B /r ib）两操作数简写（dst=src=b）
    or (ak == OK_IMM && bk == OK_REG){ ls_bit64 imv=a_imm_g:; enc_imul_ri:imv; return 0; };
    return 0;
}

open ls_bit64 do_inc:(ls_bit64)nargs{
    // 1 操作数 inc r → FF /0
    enc_grp5_r:0;
    return 0;
}
open ls_bit64 do_dec:(ls_bit64)nargs{
    enc_grp5_r:1;
    return 0;
}

// ============================================================
// ★ 2026-12-17（第4步）：loop rel8（E2 cb）—— 自己解算，不用 fixup
//   为什么不用 fix_add：fix_apply 的 PC 相对只按 flen==4 判；rel8 太短。
//   前向引用（label 还在后面）：loop 目标常是函数内回跳 → 先记「待填」，
//   等 decode_insts 全部编完（label 已定义）后由 loop_patch_all 统一回填。
// ============================================================
ls_bit64 lp_n;
ls_bit64 lp_off;     // 占位（rel8 字节）的段内偏移
ls_bit64 lp_sym;
ls_bit64 lp_symlen;
open const ls_bit64 LP_CAP = 4096;

open ls_bit64 loop_reset:(){
    lp_n = 0;
    lp_off = ls_alloc:(LP_CAP * 8);
    lp_sym = ls_alloc:(LP_CAP * 8);
    lp_symlen = ls_alloc:(LP_CAP * 8);
    return 0;
}

open ls_bit64 do_loop:(ls_bit64)nargs{
    ls_bit64 ak = a_kind_g:;
    or (ak != OK_SYM){ return 0 - 1; };
    ls_bit64 sym = a_sym_g:; ls_bit64 sl = a_symlen_g:;
    ls_bit64 o = toff:;
    ls_bit64 ok = sym_lookup_def:sym,nlen:sl;
    or (ok == 1){
        ls_bit64 val = g_lbl_off - (o + 2);
        e1:226;                 // E2
        e1:(val & 255);
        return 0;
    };
    // 未定义 → 占位 E2 00 + 记待填（label 定义后统一回填）
    e1:226;
    e1:0;
    ls_bit64 k = lp_n;
    ls_plat_store64:(lp_off + k * 8), v:(o + 1);
    ls_plat_store64:(lp_sym + k * 8), v:sym;
    ls_plat_store64:(lp_symlen + k * 8), v:sl;
    lp_n = k + 1;
    return 0;
}

// decode_insts 全部编完后调：回填所有 loop 的 rel8
open ls_bit64 loop_patch_all:(){
    ls_bit64 k = 0;
    loop (; k < lp_n ; ; ;) {
        ls_bit64 off = ls_plat_load64:(lp_off + k * 8);
        ls_bit64 sym = ls_plat_load64:(lp_sym + k * 8);
        ls_bit64 sl  = ls_plat_load64:(lp_symlen + k * 8);
        ls_bit64 ok = sym_lookup_def:sym,nlen:sl;
        or (ok == 1){
            ls_bit64 val = g_lbl_off - (off + 1);   // off 是 rel8 字段本身；下一条指令=off+1
            ls_bit64 base = sec_buf_g:SECT_TEXT;
            ls_plat_store1:(base + off), v:(val & 255);
        };
        k = k + 1;
    };
    return 0;
}

open ls_bit64 do_movzx:(ls_bit64)opc,(ls_bit64)w,(ls_bit64)nargs{
    // a=src(reg/mem), b=dst(reg)：0F B6/B7/BE/BF /r，reg=b(dst)
    ls_bit64 bk = b_kind_g:;
    or (bk != OK_REG){ return 0; };
    ls_bit64 ak = a_kind_g:;
    // ★ 2026-12-18：mem→reg（movzbq (%rbp),%rax）
    or (ak == OK_MEM){ enc_movzx_m:opc,w:w; return 0; };
    or (ak != OK_REG){ return 0; };
    ls_bit64 ba = a_reg_g:;
    ls_bit64 bb = b_reg_g:;
    ls_bit64 rbit = 0;
    or (bb >= 8){ rbit = 1; };
    ls_bit64 bbit = 0;
    or (ba >= 8){ bbit = 1; };
    ls_bit64 wbit = 0;
    or (w == 8){ wbit = 1; };
    or (wbit == 1 || rbit == 1 || bbit == 1){
        ls_bit64 rv = 64 + (wbit << 3) + (rbit << 2) + bbit;
        e1:rv;
    };
    e1:15;
    e1:opc;
    enc_modrm:3, reg:bb, rm:ba;
    return 0;
}

open ls_bit64 do_movsxd:(ls_bit64)nargs{
    // movslq: 48 63 /r（movsxd）
    ls_bit64 ak = a_kind_g:;
    ls_bit64 bk = b_kind_g:;
    // ★ 2026-12-18：mem→reg（movslq (%rbp),%rax）
    or (ak == OK_MEM && bk == OK_REG){ enc_movsxd_m:; return 0; };
    or (ak != OK_REG || bk != OK_REG){ return 0; };
    ls_bit64 ba = a_reg_g:;
    ls_bit64 bb = b_reg_g:;
    ls_bit64 rbit = 0;
    or (bb >= 8){ rbit = 1; };
    ls_bit64 bbit = 0;
    or (ba >= 8){ bbit = 1; };
    e1:(72 + (rbit << 2) + bbit);
    e1:99;
    enc_modrm:3, reg:bb, rm:ba;
    return 0;
}

open ls_bit64 do_sse_mov:(ls_bit64)pfx,(ls_bit64)opc,(ls_bit64)w,(ls_bit64)nargs{
    ls_bit64 ak = a_kind_g:;
    ls_bit64 bk = b_kind_g:;
    or (ak == OK_REG && bk == OK_REG){ enc_sse_rr:pfx, op:opc, w:w; return 0; };
    or (ak == OK_MEM && bk == OK_REG){ enc_sse_rm:pfx, op:opc, w:w; return 0; };
    or (ak == OK_REG && bk == OK_MEM){ enc_sse_mr:pfx, op:opc, w:w; return 0; };
    return 0;
}

open ls_bit64 do_sse_rm:(ls_bit64)pfx,(ls_bit64)opc,(ls_bit64)nargs{
    ls_bit64 ak = a_kind_g:;
    ls_bit64 bk = b_kind_g:;
    or (ak == OK_REG && bk == OK_REG){ enc_sse_rr:pfx, op:opc, w:0; return 0; };
    or (ak == OK_MEM && bk == OK_REG){ enc_sse_rm:pfx, op:opc, w:0; return 0; };
    return 0;
}

open ls_bit64 do_sse_cvt:(ls_bit64)pfx,(ls_bit64)opc,(ls_bit64)w,(ls_bit64)nargs{
    // src=a(reg GPR 或 mem), dst=b(reg XMM)
    ls_bit64 ak = a_kind_g:;
    ls_bit64 bk = b_kind_g:;
    or (ak == OK_REG && bk == OK_REG){ enc_sse_rr:pfx, op:opc, w:w; return 0; };
    or (ak == OK_MEM && bk == OK_REG){ enc_sse_rm:pfx, op:opc, w:w; return 0; };
    return 0;
}

open ls_bit64 do_movd:(ls_bit64)nargs{
    // SSE: movd r/m32, xmm → 66 0F 6E /r (xmm=reg=dst) ; movd xmm, r/m32 → 66 0F 7E /r
    ls_bit64 ak = a_kind_g:;
    ls_bit64 bk = b_kind_g:;
    // ★ 2026-12-26：方向判定 —— a 是 xmm → 66 0F 7E /r（xmm 是源）
    or (ak == OK_REG && bk == OK_REG){
        ls_bit64 ac = a_cls_g:; ls_bit64 bc = b_cls_g:;
        or (ac == RC_XMM && bc == RC_GPR){ enc_movd_xg:; return 0; };
        or (ac == RC_GPR && bc == RC_XMM){ enc_sse_rr:102, op:110, w:0; return 0; };
        enc_sse_rr:102, op:110, w:0; return 0;
    };
    or (ak == OK_MEM && bk == OK_REG){ enc_sse_rm:102, op:110, w:0; return 0; };
    return 0;
}

open ls_bit64 do_cvttss2si:(ls_bit64)nargs{
    ls_bit64 ak = a_kind_g:;
    ls_bit64 bk = b_kind_g:;
    or (ak == OK_REG && bk == OK_REG){ enc_sse_rr:243, op:44, w:0; return 0; };
    or (ak == OK_MEM && bk == OK_REG){ enc_sse_rm:243, op:44, w:0; return 0; };
    return 0;
}

// ---- 位宽后缀识别：q=8 l=4 w=2 b=1；返回 0=无后缀 ----
//   p 指向助记符尾字符之后的字节。若之后只剩 "q"/"l"/"w"/"b" 就返回宽度
open ls_bit64 suffix_w:(ls_bit64)sufc{
    or (sufc == 113){ return 8; };   // q
    or (sufc == 108){ return 4; };   // l
    or (sufc == 119){ return 2; };   // w
    or (sufc == 98){ return 1; };    // b
    return 0;
}

// 助记符带宽度后缀的公共入口：mn2 是去掉后缀的名字（用于 mm 比较），sufc 是后缀字符
//   用两条 mm 匹配：先判「完整助记符+后缀」，再走 dispatch_core
open ls_bit64 dispatch_op:(ls_bit64)nargs{
    // ---- 无操作数 ----
    or (mm:"ret"){ enc_ret:; return 0; };
    or (mm:"leave"){ enc_leave:; return 0; };
    or (mm:"nop"){ enc_e1_dummy:; return 0; };
    or (mm:"syscall"){ e1:15; e1:5; return 0; };    // 0F 05
    or (mm:"hlt"){ e1:244; return 0; };              // F4
    or (mm:"cltq"){ e1:72; e1:152; return 0; };      // 48 98 (cdqe)
    or (mm:"cqto"){ e1:72; e1:153; return 0; };      // 48 99 (cqo)
    or (mm:"cqo"){ e1:72; e1:153; return 0; };
    // ---- push/pop ----
    or (mm:"pushq"){ set_ow:8; enc_push_r:; return 0; };
    or (mm:"popq"){ set_ow:8; enc_pop_r:; return 0; };
    or (mm:"push"){ enc_push_r:; return 0; };
    or (mm:"pop"){ enc_pop_r:; return 0; };
    // ---- mov 族 ----
    or (mm:"mov"){ return do_mov:nargs; };
    or (mm:"movq"){ set_ow:8; return do_mov:nargs; };
    or (mm:"movl"){ set_ow:4; return do_mov:nargs; };
    or (mm:"movw"){ set_ow:2; return do_mov:nargs; };
    or (mm:"movb"){ set_ow:1; return do_mov:nargs; };
    or (mm:"movabs"){ set_ow:8; return do_mov:nargs; };
    // 零/符号扩展传送 movz*/movs*：0F B6/B7/BE/BF + REX.W
    or (mm:"movzbq"){ return do_movzx:182, w:8, nargs:nargs; };
    or (mm:"movzbl"){ return do_movzx:182, w:4, nargs:nargs; };
    or (mm:"movzbw"){ return do_movzx:182, w:2, nargs:nargs; };
    or (mm:"movzwq"){ return do_movzx:183, w:8, nargs:nargs; };
    or (mm:"movzwl"){ return do_movzx:183, w:4, nargs:nargs; };
    or (mm:"movsbq"){ return do_movzx:190, w:8, nargs:nargs; };
    or (mm:"movsbl"){ return do_movzx:190, w:4, nargs:nargs; };
    or (mm:"movsbw"){ return do_movzx:190, w:2, nargs:nargs; };
    or (mm:"movswq"){ return do_movzx:191, w:8, nargs:nargs; };
    or (mm:"movswl"){ return do_movzx:191, w:4, nargs:nargs; };
    or (mm:"movslq"){ return do_movsxd:nargs; };
    // ---- 算术 group1 ----
    or (mm:"add"){ return do_grp1:0,nargs:nargs; };
    or (mm:"or"){ return do_grp1:1,nargs:nargs; };
    or (mm:"adc"){ return do_grp1:2,nargs:nargs; };
    or (mm:"sbb"){ return do_grp1:3,nargs:nargs; };
    or (mm:"and"){ return do_grp1:4,nargs:nargs; };
    or (mm:"sub"){ return do_grp1:5,nargs:nargs; };
    or (mm:"xor"){ return do_grp1:6,nargs:nargs; };
    or (mm:"cmp"){ return do_grp1:7,nargs:nargs; };
    or (mm:"addw"){ set_ow:2; return do_grp1:0,nargs:nargs; };
    or (mm:"addb"){ set_ow:1; return do_grp1:0,nargs:nargs; };
    or (mm:"subw"){ set_ow:2; return do_grp1:5,nargs:nargs; };
    or (mm:"subb"){ set_ow:1; return do_grp1:5,nargs:nargs; };
    or (mm:"orw"){ set_ow:2; return do_grp1:1,nargs:nargs; };
    or (mm:"orb"){ set_ow:1; return do_grp1:1,nargs:nargs; };
    or (mm:"andw"){ set_ow:2; return do_grp1:4,nargs:nargs; };
    or (mm:"andb"){ set_ow:1; return do_grp1:4,nargs:nargs; };
    or (mm:"xorw"){ set_ow:2; return do_grp1:6,nargs:nargs; };
    or (mm:"xorb"){ set_ow:1; return do_grp1:6,nargs:nargs; };
    or (mm:"sarw"){ set_ow:2; return do_shift:7,nargs:nargs; };
    or (mm:"sarb"){ set_ow:1; return do_shift:7,nargs:nargs; };
    or (mm:"addq"){ set_ow:8; return do_grp1:0,nargs:nargs; };
    or (mm:"addl"){ set_ow:4; return do_grp1:0,nargs:nargs; };
    or (mm:"orq"){ set_ow:8; return do_grp1:1,nargs:nargs; };
    or (mm:"orl"){ set_ow:4; return do_grp1:1,nargs:nargs; };
    or (mm:"andq"){ set_ow:8; return do_grp1:4,nargs:nargs; };
    or (mm:"andl"){ set_ow:4; return do_grp1:4,nargs:nargs; };
    or (mm:"subq"){ set_ow:8; return do_grp1:5,nargs:nargs; };
    or (mm:"subl"){ set_ow:4; return do_grp1:5,nargs:nargs; };
    or (mm:"xorq"){ set_ow:8; return do_grp1:6,nargs:nargs; };
    or (mm:"xorl"){ set_ow:4; return do_grp1:6,nargs:nargs; };
    or (mm:"cmpq"){ set_ow:8; return do_grp1:7,nargs:nargs; };
    or (mm:"cmpl"){ set_ow:4; return do_grp1:7,nargs:nargs; };
    or (mm:"cmpw"){ set_ow:2; return do_grp1:7,nargs:nargs; };
    or (mm:"cmpb"){ set_ow:1; return do_grp1:7,nargs:nargs; };
    or (mm:"test"){ return do_test:nargs; };
    or (mm:"testq"){ set_ow:8; return do_test:nargs; };
    or (mm:"testl"){ set_ow:4; return do_test:nargs; };
    or (mm:"testw"){ set_ow:2; return do_test:nargs; };
    or (mm:"testb"){ set_ow:1; return do_test:nargs; };
    // ---- 一元 / 乘除 ----
    or (mm:"imul"){ return do_imul:nargs; };
    or (mm:"imulq"){ set_ow:8; return do_imul:nargs; };
    or (mm:"imull"){ set_ow:4; return do_imul:nargs; };
    or (mm:"mul"){ enc_grp3_r:4; return 0; };
    or (mm:"mulq"){ set_ow:8; enc_grp3_r:4; return 0; };
    or (mm:"mull"){ set_ow:4; enc_grp3_r:4; return 0; };
    or (mm:"idiv"){ enc_divg:7; return 0; };
    or (mm:"idivq"){ set_ow:8; enc_divg:7; return 0; };
    or (mm:"idivl"){ set_ow:4; enc_divg:7; return 0; };
    or (mm:"div"){ enc_divg:6; return 0; };
    or (mm:"divq"){ set_ow:8; enc_divg:6; return 0; };
    or (mm:"divl"){ set_ow:4; enc_divg:6; return 0; };
    or (mm:"neg"){ enc_grp3_r:3; return 0; };
    or (mm:"negq"){ set_ow:8; enc_grp3_r:3; return 0; };
    or (mm:"negl"){ set_ow:4; enc_grp3_r:3; return 0; };
    or (mm:"negw"){ set_ow:2; enc_grp3_r:3; return 0; };
    or (mm:"negb"){ set_ow:1; enc_grp3_r:3; return 0; };
    or (mm:"not"){ enc_grp3_r:2; return 0; };
    or (mm:"notq"){ set_ow:8; enc_grp3_r:2; return 0; };
    or (mm:"notl"){ set_ow:4; enc_grp3_r:2; return 0; };
    or (mm:"notw"){ set_ow:2; enc_grp3_r:2; return 0; };
    or (mm:"notb"){ set_ow:1; enc_grp3_r:2; return 0; };
    or (mm:"inc"){ return do_inc:nargs; };
    or (mm:"incq"){ set_ow:8; return do_inc:nargs; };
    or (mm:"incl"){ set_ow:4; return do_inc:nargs; };
    or (mm:"incw"){ set_ow:2; return do_inc:nargs; };
    or (mm:"incb"){ set_ow:1; return do_inc:nargs; };
    or (mm:"dec"){ return do_dec:nargs; };
    or (mm:"decq"){ set_ow:8; return do_dec:nargs; };
    or (mm:"decl"){ set_ow:4; return do_dec:nargs; };
    or (mm:"decw"){ set_ow:2; return do_dec:nargs; };
    or (mm:"decb"){ set_ow:1; return do_dec:nargs; };
    // ---- 移位 ----
    or (mm:"shl"){ return do_shift:4,nargs:nargs; };
    or (mm:"shr"){ return do_shift:5,nargs:nargs; };
    or (mm:"sar"){ return do_shift:7,nargs:nargs; };
    or (mm:"sal"){ return do_shift:4,nargs:nargs; };
    or (mm:"shlq"){ set_ow:8; return do_shift:4,nargs:nargs; };
    or (mm:"shll"){ set_ow:4; return do_shift:4,nargs:nargs; };
    or (mm:"shrq"){ set_ow:8; return do_shift:5,nargs:nargs; };
    or (mm:"shrl"){ set_ow:4; return do_shift:5,nargs:nargs; };
    or (mm:"sarq"){ set_ow:8; return do_shift:7,nargs:nargs; };
    or (mm:"sarl"){ set_ow:4; return do_shift:7,nargs:nargs; };
    or (mm:"salq"){ set_ow:8; return do_shift:4,nargs:nargs; };
    or (mm:"shrw"){ set_ow:2; return do_shift:5,nargs:nargs; };
    or (mm:"shlw"){ set_ow:2; return do_shift:4,nargs:nargs; };
    or (mm:"shrb"){ set_ow:1; return do_shift:5,nargs:nargs; };
    or (mm:"shlb"){ set_ow:1; return do_shift:4,nargs:nargs; };
    // ---- setcc ----
    or (mm:"seta"){ enc_setcc_r:7; return 0; };
    or (mm:"setae"){ enc_setcc_r:3; return 0; };
    or (mm:"setb"){ enc_setcc_r:2; return 0; };
    or (mm:"setbe"){ enc_setcc_r:6; return 0; };
    or (mm:"setg"){ enc_setcc_r:15; return 0; };
    or (mm:"setge"){ enc_setcc_r:13; return 0; };
    or (mm:"setl"){ enc_setcc_r:12; return 0; };
    or (mm:"setle"){ enc_setcc_r:14; return 0; };
    or (mm:"sete"){ enc_setcc_r:4; return 0; };
    or (mm:"setne"){ enc_setcc_r:5; return 0; };
    or (mm:"setz"){ enc_setcc_r:4; return 0; };
    or (mm:"setnz"){ enc_setcc_r:5; return 0; };
    or (mm:"sets"){ enc_setcc_r:8; return 0; };
    or (mm:"setns"){ enc_setcc_r:9; return 0; };
    // ---- 控制流 ----
    or (mm:"call"){ return do_call:; };
    or (mm:"callq"){ return do_call:; };
    or (mm:"jmp"){ return do_jmp:; };
    or (mm:"lea"){ return do_lea:; };
    or (mm:"leaq"){ set_ow:8; return do_lea:; };
    or (mm:"je"){ return do_jcc:4; };
    or (mm:"jne"){ return do_jcc:5; };
    or (mm:"jz"){ return do_jcc:4; };
    or (mm:"jnz"){ return do_jcc:5; };
    or (mm:"jl"){ return do_jcc:12; };
    or (mm:"jle"){ return do_jcc:14; };
    or (mm:"jg"){ return do_jcc:15; };
    or (mm:"jge"){ return do_jcc:13; };
    or (mm:"jb"){ return do_jcc:2; };
    or (mm:"jbe"){ return do_jcc:6; };
    or (mm:"ja"){ return do_jcc:7; };
    or (mm:"jae"){ return do_jcc:3; };
    or (mm:"js"){ return do_jcc:8; };
    or (mm:"jns"){ return do_jcc:9; };
    or (mm:"loop"){ return do_loop:nargs; };
    // ---- SSE ----
    or (mm:"movss"){ return do_sse_mov:243, op:16, w:0, nargs:nargs; };
    or (mm:"movsd"){ return do_sse_mov:242, op:16, w:0, nargs:nargs; };
    or (mm:"movapd"){ return do_sse_mov:102, op:40, w:0, nargs:nargs; };
    or (mm:"movaps"){ return do_sse_mov:0, op:40, w:0, nargs:nargs; };
    or (mm:"movups"){ return do_sse_mov:0, op:16, w:0, nargs:nargs; };
    or (mm:"movd"){ return do_movd:nargs; };
    or (mm:"addsd"){ return do_sse_rm:242, op:88, nargs:nargs; };
    or (mm:"subsd"){ return do_sse_rm:242, op:92, nargs:nargs; };
    or (mm:"mulsd"){ return do_sse_rm:242, op:89, nargs:nargs; };
    or (mm:"divsd"){ return do_sse_rm:242, op:94, nargs:nargs; };
    or (mm:"addss"){ return do_sse_rm:243, op:88, nargs:nargs; };
    or (mm:"subss"){ return do_sse_rm:243, op:92, nargs:nargs; };
    or (mm:"mulss"){ return do_sse_rm:243, op:89, nargs:nargs; };
    or (mm:"divss"){ return do_sse_rm:243, op:94, nargs:nargs; };
    or (mm:"ucomisd"){ return do_sse_rm:102, op:46, nargs:nargs; };
    or (mm:"comisd"){ return do_sse_rm:102, op:47, nargs:nargs; };
    or (mm:"ucomiss"){ return do_sse_rm:0, op:46, nargs:nargs; };
    or (mm:"comiss"){ return do_sse_rm:0, op:47, nargs:nargs; };
    or (mm:"cvtsi2sdq"){ return do_sse_cvt:242, op:42, w:1, nargs:nargs; };
    or (mm:"cvtsi2sdl"){ return do_sse_cvt:242, op:42, w:0, nargs:nargs; };
    or (mm:"cvtsi2ssq"){ return do_sse_cvt:243, op:42, w:1, nargs:nargs; };
    or (mm:"cvtsi2ssl"){ return do_sse_cvt:243, op:42, w:0, nargs:nargs; };
    or (mm:"cvtss2sd"){ return do_sse_rm:243, op:90, nargs:nargs; };
    or (mm:"cvtsd2ss"){ return do_sse_rm:242, op:90, nargs:nargs; };
    or (mm:"cvttsd2si"){ return do_sse_cvt:242, op:44, w:1, nargs:nargs; };
    or (mm:"cvttsd2siq"){ return do_sse_cvt:242, op:44, w:1, nargs:nargs; };
    or (mm:"cvttss2si"){ return do_cvttss2si:nargs; };
    // ★ 2026-12-17（S6/T2）：未识别助记符 → 报错（不再静默 0 字节）
    asm_err:"LSA: unknown mnemonic: ", nm:g_cur_op, nmlen:g_cur_oplen;
    return 0 - 1;
}

// ---- mov 分派 ----
//   reg,reg→enc_mov_rr ; reg,mem→enc_mov_rm ; mem,reg→enc_mov_mr ; imm,reg→enc_mov_ri
//   注意 A=args0(源) B=args1(目的)；连山 mov:a,b => a=src b=dst
open ls_bit64 do_mov:(ls_bit64)nargs{
    ls_bit64 ak = a_kind_g:;
    ls_bit64 bk = b_kind_g:;
    // ★ 2026-12-21：GPR↔XMM 的 movq（编译器浮点装箱用 movq %rax,%xmm0 / movq %xmm0,%rax）
    or (ak == OK_REG && bk == OK_REG){
        ls_bit64 ac = a_cls_g:; ls_bit64 bc = b_cls_g:;
        or (ac == RC_XMM && bc == RC_GPR){ enc_movq_xg:; return 0; };
        or (ac == RC_GPR && bc == RC_XMM){ enc_movq_gx:; return 0; };
    };
    // a=reg,b=reg
    or (ak == OK_REG && bk == OK_REG){ enc_mov_rr:; return 0; };
    // a=reg,b=mem  (mov %reg,(mem)) → mr 形态（reg=src=b? 这里 a 是 reg 源）
    //   连山 mov:a:RAX,b:mem => 把 RAX 存到 mem：reg=a(源) rm=mem → enc_mov_mr 用 b_reg? 
    //   重定义：enc_mov_mr 用 b_reg 作 reg 字段。但这里 a 是寄存器。
    //   统一：mem 情形，寄存器在 a → 走 mr（reg=a）。需 enc_mov_mr 支持用 a。
    //   简化：提供 mov_mem_from_a 直接用 a_reg。
    or (ak == OK_REG && bk == OK_MEM){
        ls_bit64 ac2 = a_cls_g:;
        // ★ 2026-12-26：movq %xmm, mem → 66 0F D6 /r（否则会把 xmm 当 GPR 编成 movq %rax,...）
        or (ac2 == RC_XMM){ enc_movq_xm:; return 0; };
        enc_mov_store_a:; return 0;
    };
    // a=mem,b=reg  (mov (mem),%reg) → rm 形态 reg=dst=b rm=mem
    or (ak == OK_MEM && bk == OK_REG){ enc_mov_load_b:; return 0; };
    // a=imm,b=reg
    or (ak == OK_IMM && bk == OK_REG){ enc_mov_ri:; return 0; };
    // ★ 2026-12-18：a=imm,b=mem  (mov $5, (%rbp)) → C7 /0 id
    or (ak == OK_IMM && bk == OK_MEM){ enc_mov_mi:; return 0; };
    return 0;
}

open ls_bit64 do_grp1:(ls_bit64)op,(ls_bit64)nargs{
    ls_bit64 ak = a_kind_g:;
    ls_bit64 bk = b_kind_g:;
    or (ak == OK_REG && bk == OK_REG){ enc_grp1_rr:op; return 0; };
    or (ak == OK_REG && bk == OK_MEM){ enc_grp1_reg_mem:op; return 0; };   // a=reg 源,mem 目的
    or (ak == OK_MEM && bk == OK_REG){ enc_grp1_mem_reg:op; return 0; };
    or (ak == OK_IMM && bk == OK_REG){ ls_bit64 iv=a_imm_g:; enc_grp1_ri:op,imm:iv; return 0; };
    // ★ 2026-12-18：a=imm,b=mem  (addq $5,(%rbp)) → 83/81 /digit
    or (ak == OK_IMM && bk == OK_MEM){ ls_bit64 iv2=a_imm_g:; enc_grp1_mi:op,imm:iv2; return 0; };
    return 0;
}

open ls_bit64 do_test:(ls_bit64)nargs{
    ls_bit64 ak = a_kind_g:;
    ls_bit64 bk = b_kind_g:;
    or (ak == OK_REG && bk == OK_REG){ enc_test_rr:; return 0; };
    or (ak == OK_IMM && bk == OK_REG){ ls_bit64 iv=a_imm_g:; enc_test_ri:iv; return 0; };
    // ★ 2026-12-18：mem 源/目的
    or (ak == OK_REG && bk == OK_MEM){ enc_test_rr:; return 0; };
    or (ak == OK_MEM && bk == OK_REG){ enc_test_rr:; return 0; };
    or (ak == OK_IMM && bk == OK_MEM){ ls_bit64 iv3=a_imm_g:; enc_test_mi:iv3; return 0; };
    return 0;
}

open ls_bit64 do_shift:(ls_bit64)digit,(ls_bit64)nargs{
    ls_bit64 ak = a_kind_g:;
    ls_bit64 bk = b_kind_g:;
    or (ak == OK_IMM){
        ls_bit64 iv=a_imm_g:;
        or (bk == OK_MEM){ enc_shift_mi:digit,imm:iv; return 0; };
        enc_shift_ri:digit,imm:iv;
        return 0;
    };
    or (ak == OK_REG){
        // %cl 计数：D3 /digit（a 已是 %cl，目标在 b）
        // ★ 2026-12-26：a=%cl 是计数不是数据 —— 宽度要看 b（否则 cur_w 取 a_w=1 → shlb）
        or (bk == OK_MEM){ enc_shift_mcl:digit; return 0; };
        or (bk == OK_REG){
            ls_bit64 bw = b_w_g:;
            or (bw != 0){ set_ow:bw; };
        };
        enc_shift_cl:digit;
        return 0;
    };
    return 0;
}

// ============================================================
// 程序级遍历：top { functions:[ {insts:[...]}, ... ] }
//   as_enc 需先 enc_reset。所有函数指令连续编码到同一 text 缓冲。
// ============================================================
open ls_bit64 decode_program:(){
    asm_setup:;
    fp_reset:;
    ls_bit64 rc = js_expect:123;   // '{'
    or (rc < 0){ return 0 - 1; };
    loop (; ; ; ;) {
        js_skip_ws:;
        ls_bit64 c = js_peek:;
        or (c == 125){ js_expect:125; loopStop; };
        or (c == 44){ js_expect:44; };
        ls_bit64 c2 = js_peek:;
        or (c2 != 44 && c2 != 125){
            ls_bit64 rc2 = js_string:;
            ls_bit64 f2 = is_fail:rc2;
            or (f2 == 1){ return 0 - 1; };   // ★ 2026-12-20：空文件/截断 JSON 不能再空转
            ls_bit64 key = js_get_str_ptr:;
            ls_bit64 klen = js_get_str_len:;
            js_expect:58;
            ls_bit64 kfun = kstr:key,klen:klen,lit:"functions";
            or (kfun == 1){ decode_functions:; };
            ls_bit64 kmod = kstr:key,klen:klen,lit:"module";
            or (kmod == 1){
                ls_bit64 mrc = js_string:;
                ls_bit64 mf = is_fail:mrc;
                or (mf == 1){ return 0 - 1; };
                g_module_ptr = js_get_str_ptr:;
                g_module_len = js_get_str_len:;
            };
            or (kfun != 1 && kmod != 1){ js_skip_value:; };
        };
    };
    fp_emit:;
    return 0;
}

open ls_bit64 decode_functions:(){
    js_expect:91;   // '['
    loop (; ; ; ;) {
        js_skip_ws:;
        ls_bit64 c = js_peek:;
        or (c == 0){ return 0 - 1; };   // ★ 2026-12-20：截断（数组没闭合）→ 退出
        or (c == 93){ js_expect:93; loopStop; };
        or (c == 44){ js_expect:44; };
        ls_bit64 c2 = js_peek:;
        or (c2 != 44 && c2 != 93){
            ls_bit64 dfr = decode_function:;
            ls_bit64 dff = is_fail:dfr;
            or (dff == 1){ return 0 - 1; };
        };
    };
    return 0;
}

open ls_bit64 decode_function:(){
    ls_bit64 rc = js_expect:123;   // '{'
    ls_bit64 frc = is_fail:rc;
    or (frc == 1){ return 0 - 1; };
    g_fn_name = 0; g_fn_namelen = 0; g_fn_exported = 0; g_fn_hash = 0;
    loop (; ; ; ;) {
        js_skip_ws:;
        ls_bit64 c = js_peek:;
        or (c == 0){ return 0 - 1; };   // ★ 2026-12-20：截断（对象没闭合）→ 退出
        or (c == 125){ js_expect:125; loopStop; };
        or (c == 44){ js_expect:44; };
        // ★ 2026-12-20：c2 取跳过 ws+逗号之后的当前字符，不重新 peek（原实现重复 peek 拿到同一个 ','，把每个键值对都跳过）
        js_skip_ws:;
        ls_bit64 c2 = js_peek:;
        or (c2 == 0){ return 0 - 1; };
        or (c2 != 34){ return 0 - 1; }; // 不是字符串键（坏 JSON）→ 退出，不能空转
        or (c2 != 44 && c2 != 125){
            js_string:;
            ls_bit64 key = js_get_str_ptr:;
            ls_bit64 klen = js_get_str_len:;
            ls_bit64 ec = js_expect:58;
            ls_bit64 fec = is_fail:ec;
            or (fec == 1){ return 0 - 1; };
            ls_bit64 kname = kstr:key,klen:klen,lit:"name";
            or (kname == 1){
                ls_bit64 rs = js_string:;
                ls_bit64 fs = is_fail:rs;
                or (fs == 1){ return 0 - 1; };
                g_fn_name = js_get_str_ptr:;
                g_fn_namelen = js_get_str_len:;
            };
            ls_bit64 kexp = kstr:key,klen:klen,lit:"exported";
            or (kexp == 1){ js_skip_ws:; ls_bit64 pk=js_peek:; or (pk==116){ g_fn_exported=1; }; js_skip_value:; };
            ls_bit64 khash = kstr:key,klen:klen,lit:"hash";
            or (khash == 1){ js_skip_ws:; js_int:; g_fn_hash = js_get_int:; };
            ls_bit64 kinst = kstr:key,klen:klen,lit:"insts";
            or (kinst == 1){
                // 进入 insts 前：定义函数符号 → 在 text 当前位置；记指纹条目
                fn_define_symbol:;
                fn_record_fp:;
                decode_insts:;
            };
            or (kinst != 1 && kname != 1 && kexp != 1 && khash != 1){ js_skip_value:; };
        };
    };
    return 0;
}

// 定义当前函数符号。
// ★ 2026-12-20（指纹/前缀口径对齐 .ls 路线）：
//   - 有 JSON 顶层 "module" 时：main → _main；其余 → _<module>_<name>（name 保留原样，含
//     FALSE_FUNC_ASSEMBLER_ 前缀），与 codegen.ls 的 cg_emit_fn_sym 口径一致。
//   - 无 "module" 字段（旧 JSON 契约）→ 保持旧行为：去 FALSE_FUNC_ASSEMBLER_ 前缀 + _name。
open ls_bit64 fn_define_symbol:(){
    or (g_fn_name == 0){ return 0; };
    ls_bit64 nm = g_fn_name; ls_bit64 nl = g_fn_namelen;
    // 是不是 main？
    ls_bit64 ismain = 0;
    or (nl == 4){ ismain = kstr:nm,nlen:nl,lit:"main"; };
    or (g_module_len > 0){
        // ---- 新口径：带模块前缀 ----
        or (ismain == 1){
            // main → _main
            ls_bit64 nb0 = ls_alloc:8;
            ls_plat_store1:nb0, v:95;
            ls_bit64 j0 = 0;
            loop (; j0 < 4 ; j0 = j0 + 1 ;0;) {
                ls_bit64 ch0 = ls_plat_load1:(nm + j0);
                ls_plat_store1:(nb0 + 1 + j0), v:ch0;
            };
            ls_plat_store1:(nb0 + 5), v:0;
            ls_bit64 off0 = toff:;
            sym_define:nb0, nlen:5, sect:SECT_TEXT, off:off0, globl:g_fn_exported;
            return 0;
        };
        // _<module>_<name>
        ls_bit64 tot = 1 + g_module_len + 1 + nl;
        ls_bit64 nbm = ls_alloc:(tot + 2);
        ls_plat_store1:nbm, v:95;
        ls_bit64 i1 = 0;
        loop (; i1 < g_module_len ; i1 = i1 + 1 ;0;) {
            ls_bit64 chm = ls_plat_load1:(g_module_ptr + i1);
            ls_plat_store1:(nbm + 1 + i1), v:chm;
        };
        ls_plat_store1:(nbm + 1 + g_module_len), v:95;
        ls_bit64 i2 = 0;
        loop (; i2 < nl ; i2 = i2 + 1 ;0;) {
            ls_bit64 chn = ls_plat_load1:(nm + i2);
            ls_plat_store1:(nbm + 1 + g_module_len + 1 + i2), v:chn;
        };
        ls_plat_store1:(nbm + tot), v:0;
        ls_bit64 off1 = toff:;
        sym_define:nbm, nlen:tot, sect:SECT_TEXT, off:off1, globl:g_fn_exported;
        return 0;
    };
    // ---- 旧口径：去前缀 + _ ----
    ls_bit64 pfx="FALSE_FUNC_ASSEMBLER_";
    ls_bit64 ispre = str_has_prefix:pfx,len:21,nm:nm;
    or (ispre == 1){ nm = nm + 21; nl = nl - 21; };
    ls_bit64 c0 = ls_plat_load1:nm;
    or (c0 != 95){
        ls_bit64 nb = ls_alloc:(nl + 2);
        ls_plat_store1:nb, v:95;
        ls_bit64 ii = 0;
        loop (; ii < nl ; ; ;) { ls_bit64 ch=ls_plat_load1:(nm + ii); ls_plat_store1:(nb + 1 + ii), v:ch; ii = ii + 1; };
        ls_plat_store1:(nb + 1 + nl), v:0;
        nm = nb; nl = nl + 1;
    };
    ls_bit64 off = toff:;   // 当前 text 段内偏移
    sym_define:nm, nlen:nl, sect:SECT_TEXT, off:off, globl:g_fn_exported;
    return 0;
}

// ★ 2026-12-20：当前函数的指纹条目（与 codegen.ls 的 __lsfinger 口径逐字节对齐）
//   main → "main"；其余 → "<module>_<name>"（name 保留原样，含 FALSE_FUNC_ASSEMBLER_ 前缀）
//   无 module 字段（旧 JSON 契约）→ 用旧符号名口径（去前缀后的 name），保持老用例可用
open ls_bit64 fn_record_fp:(){
    or (g_fn_hash == 0){ return 0; };
    or (g_fn_name == 0){ return 0; };
    ls_bit64 nm = g_fn_name; ls_bit64 nl = g_fn_namelen;
    ls_bit64 ismain = 0;
    or (nl == 4){ ismain = kstr:nm,nlen:nl,lit:"main"; };
    or (ismain == 1){
        ls_bit64 mb = ls_alloc:8;
        ls_plat_store1:mb, v:109; ls_plat_store1:(mb+1), v:97;
        ls_plat_store1:(mb+2), v:105; ls_plat_store1:(mb+3), v:110;
        fp_add:mb,nl:4,hv:g_fn_hash;
        return 0;
    };
    or (g_module_len > 0){
        ls_bit64 tot = g_module_len + 1 + nl;
        ls_bit64 tb = ls_alloc:(tot + 4);
        ls_bit64 i = 0;
        loop (; i < g_module_len ; i = i + 1 ;0;) {
            ls_bit64 ch = ls_plat_load1:(g_module_ptr + i);
            ls_plat_store1:(tb + i), v:ch;
        };
        ls_plat_store1:(tb + g_module_len), v:95;
        ls_bit64 j = 0;
        loop (; j < nl ; j = j + 1 ;0;) {
            ls_bit64 ch2 = ls_plat_load1:(nm + j);
            ls_plat_store1:(tb + g_module_len + 1 + j), v:ch2;
        };
        fp_add:tb,nl:tot,hv:g_fn_hash;
        return 0;
    };
    // 旧 JSON：去 FALSE_FUNC_ASSEMBLER_ 前缀
    ls_bit64 pfx="FALSE_FUNC_ASSEMBLER_";
    ls_bit64 ispre = str_has_prefix:pfx,len:21,nm:nm;
    or (ispre == 1){ nm = nm + 21; nl = nl - 21; };
    fp_add:nm,nl:nl,hv:g_fn_hash;
    return 0;
}

open ls_bit64 decode_insts:(){
    js_expect:91;   // '['
    loop (; ; ; ;) {
        js_skip_ws:;
        ls_bit64 c = js_peek:;
        or (c == 0){ return 0 - 1; };   // ★ 2026-12-20：insts 数组截断 → 退出
        or (c == 93){ js_expect:93; loopStop; };
        or (c == 44){ js_expect:44; };
        ls_bit64 c2 = js_peek:;
        or (c2 != 44 && c2 != 93){
            // ★ 2026-12-19（P4）：编码前保证 TEXT 段还有余量（一条指令最长 ~15B，留 64 够）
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
            decode_inst:;
            ls_bit64 wp=enc_pos:; sec_sync_text:wp;
        };
    };
    return 0;
}

// ============================================================
// 符号寻址的控制流发射（text 段）
//   call/jmp/jcc sym：E8/E9/0F8x + rel32 占位 + fixup（PC 相对）
//   lea sym(%rip)：48 8D /r + disp32 占位 + fixup（PC 相对）
//   段内偏移 = enc_pos - textbase
// ============================================================
open ls_bit64 toff:(){
    ls_bit64 base = sec_buf_g:SECT_TEXT;
    return (enc_pos:) - base;
}

open ls_bit64 do_call:(){
    ls_bit64 ak = a_kind_g:;
    or (ak == OK_SYM){
        ls_bit64 sym = a_sym_g:; ls_bit64 sl = a_symlen_g:;
        ls_bit64 o = toff:;
        e1:232;                 // E8
        e4:0;                   // rel32 占位
        fix_add:SECT_TEXT, off:(o + 1), sym:sym, symlen:sl, pcend:(o + 5), len:4;
        fix_last_ty:2;   // ★ 2026-12-26：call rel32 → X86_64_RELOC_BRANCH
        return 0;
    };
    // ★ 2026-12-19（P3）：寄存器间接（OP_REG）等形态暂不支持 → 必须报错（原来静默 0 字节）
    asm_err:"LSA: unsupported call operand: ", nm:g_cur_op, nmlen:g_cur_oplen;
    return 0;
}

open ls_bit64 do_jmp:(){
    ls_bit64 ak = a_kind_g:;
    or (ak == OK_SYM){
        ls_bit64 sym = a_sym_g:; ls_bit64 sl = a_symlen_g:;
        ls_bit64 o = toff:;
        e1:233;                 // E9
        e4:0;
        fix_add:SECT_TEXT, off:(o + 1), sym:sym, symlen:sl, pcend:(o + 5), len:4;
        fix_last_ty:2;   // ★ 2026-12-26：jmp rel32 → BRANCH
        return 0;
    };
    // ★ 2026-12-26：jmp *%reg（间接跳转 / switch 跳转表）→ FF /4（ModRM mod=11 reg=4 rm=reg）
    or (ak == OK_REG){
        ls_bit64 rn = a_reg_g:;
        ls_bit64 rb = 0;
        or (rn >= 8){ rb = 1; };
        enc_rex:0, r:0, x:0, b:rb;
        e1:255;                  // FF
        enc_modrm:3, reg:4, rm:rn;
        return 0;
    };
    // ★ 2026-12-19（P3）：不支持的操作数形态 → 报错（原来静默 0 字节）
    asm_err:"LSA: unsupported jmp operand: ", nm:g_cur_op, nmlen:g_cur_oplen;
    return 0;
}

open ls_bit64 do_jcc:(ls_bit64)cc{
    ls_bit64 ak = a_kind_g:;
    or (ak == OK_SYM){
        ls_bit64 sym = a_sym_g:; ls_bit64 sl = a_symlen_g:;
        ls_bit64 o = toff:;
        e1:15; e1:(128 + cc);     // 0F 8x
        e4:0;
        fix_add:SECT_TEXT, off:(o + 2), sym:sym, symlen:sl, pcend:(o + 6), len:4;
        fix_last_ty:2;   // ★ 2026-12-26：jcc rel32 → BRANCH
        return 0;
    };
    // ★ 2026-12-19（P3）：不支持的操作数形态 → 报错（原来静默 0 字节）
    asm_err:"LSA: unsupported jcc operand: ", nm:g_cur_op, nmlen:g_cur_oplen;
    return 0;
}

open ls_bit64 do_lea:(){
    // a=sym(mem/rip), b=reg  : lea sym(%rip), %reg
    ls_bit64 ak = a_kind_g:;
    or (ak == OK_SYM){
        ls_bit64 sym = a_sym_g:; ls_bit64 sl = a_symlen_g:;
        ls_bit64 o = toff:;
        ls_bit64 brg = b_reg_g:;
        ls_bit64 rbit = 0;
        or (brg >= 8){ rbit = 1; };
        enc_rex:1, r:rbit, x:0, b:0;
        e1:141;                 // 8D
        enc_modrm:0, reg:brg, rm:5;
        e4:0;
        fix_add:SECT_TEXT, off:(o + 3), sym:sym, symlen:sl, pcend:(o + 7), len:4;
        return 0;
    };
    // ★ 2026-12-18：a=mem, b=reg  (lea -8(%rbp), %rax) → enc_lea_m
    ls_bit64 bk = b_kind_g:;
    or (ak == OK_MEM && bk == OK_REG){ enc_lea_m:; return 0; };
    return 0;
}

// ============================================================
// 伪指令分派
//   text          : 切回 text 段（默认）
//   section name  : 切段（cstring/const/data 里我们映射到 CSTR/CONST）
//   globl name    : 标记符号导出
//   byte v / short v / long v / quad v   : 当前段写数据
//   zero n        : 当前段写 n 个 0
//   ascii "s" / asciz "s"   : 写字符串（asciz 带结尾 0）
//   操作数是 sym / imm / mem（ascii 用 sym=字符串文本，长度在 oper 名 len）
// ============================================================
ls_bit64 g_cur_sect;   // 当前数据段
ls_bit64 g_fn_name; ls_bit64 g_fn_namelen; ls_bit64 g_fn_exported;
// ★ 2026-12-20（指纹对齐 .ls 路线）：JSON 顶层 module 名 + 当前函数 hash + fingerprint 条目表
ls_bit64 g_module_ptr; ls_bit64 g_module_len;
ls_bit64 g_fn_hash;
ls_bit64 g_fp_n;
ls_bit64 g_fp_names;   // 名字串指针表（每项 8 字节占位，直接存 ptr）
ls_bit64 g_fp_lens;    // 名字长度表
ls_bit64 g_fp_hashes;  // hash 表
ls_bit64 g_fp_cap;

open ls_bit64 fp_reset:(){
    g_module_ptr = 0; g_module_len = 0; g_fn_hash = 0; g_fp_n = 0;
    g_fp_cap = 1024;
    g_fp_names = ls_alloc:(g_fp_cap * 8);
    g_fp_lens = ls_alloc:(g_fp_cap * 8);
    g_fp_hashes = ls_alloc:(g_fp_cap * 8);
    return 0;
}

// 记录一条函数指纹（名字 ptr/len + hash）；hash==0 跳过（同 codegen：0=未计算）
open ls_bit64 fp_add:(ls_bit64)np,(ls_bit64)nl,(ls_bit64)hv{
    or (hv == 0){ return 0; };
    or (g_fp_n >= g_fp_cap){
        ls_bit64 nc = g_fp_cap * 2;
        ls_bit64 on = g_fp_names; ls_bit64 ol = g_fp_lens; ls_bit64 oh = g_fp_hashes;
        g_fp_names = ls_alloc:(nc * 8);
        g_fp_lens = ls_alloc:(nc * 8);
        g_fp_hashes = ls_alloc:(nc * 8);
        ls_bit64 i = 0;
        loop (; i < g_fp_n ; i = i + 1 ;0;) {
            ls_bit64 vn = ls_plat_load64:(on + i * 8);
            ls_plat_store64:(g_fp_names + i * 8), v:vn;
            ls_bit64 vl = ls_plat_load64:(ol + i * 8);
            ls_plat_store64:(g_fp_lens + i * 8), v:vl;
            ls_bit64 vh = ls_plat_load64:(oh + i * 8);
            ls_plat_store64:(g_fp_hashes + i * 8), v:vh;
        };
        g_fp_cap = nc;
    };
    ls_plat_store64:(g_fp_names + g_fp_n * 8), v:np;
    ls_plat_store64:(g_fp_lens + g_fp_n * 8), v:nl;
    ls_plat_store64:(g_fp_hashes + g_fp_n * 8), v:hv;
    g_fp_n = g_fp_n + 1;
    return 0;
}

// 把指纹段写入 SECT_FINGER（与 codegen.ls 的 __TEXT,__lsfinger 逐字节一致）：
//   .ascii "LSFINGER1" | .long 1 (u32) | .long n (u32)
//   每条: .short name_len | .ascii "name" | .quad hash
//   .ascii "LSFINGERE"
open ls_bit64 fp_emit:(){
    or (g_fp_n == 0){ return 0; };
    // "LSFINGER1"
    sec_byte:SECT_FINGER, v:76; sec_byte:SECT_FINGER, v:83; sec_byte:SECT_FINGER, v:70;
    sec_byte:SECT_FINGER, v:73; sec_byte:SECT_FINGER, v:78; sec_byte:SECT_FINGER, v:71;
    sec_byte:SECT_FINGER, v:69; sec_byte:SECT_FINGER, v:82; sec_byte:SECT_FINGER, v:49;
    sec_uint:SECT_FINGER, v:1, nb:4;
    sec_uint:SECT_FINGER, v:g_fp_n, nb:4;
    ls_bit64 fi = 0;
    loop (; fi < g_fp_n ; fi = fi + 1 ;0;) {
        ls_bit64 np = ls_plat_load64:(g_fp_names + fi * 8);
        ls_bit64 nl = ls_plat_load64:(g_fp_lens + fi * 8);
        ls_bit64 hv = ls_plat_load64:(g_fp_hashes + fi * 8);
        sec_uint:SECT_FINGER, v:nl, nb:2;
        sec_raw:SECT_FINGER, src:np, n:nl;
        sec_uint:SECT_FINGER, v:hv, nb:8;
    };
    // "LSFINGERE"
    sec_byte:SECT_FINGER, v:76; sec_byte:SECT_FINGER, v:83; sec_byte:SECT_FINGER, v:70;
    sec_byte:SECT_FINGER, v:73; sec_byte:SECT_FINGER, v:78; sec_byte:SECT_FINGER, v:71;
    sec_byte:SECT_FINGER, v:69; sec_byte:SECT_FINGER, v:82; sec_byte:SECT_FINGER, v:69;
    return 0;
}

// ★ 2026-12-26：.lsa 路由专用开关 —— 1 = 数据伪指令留在当前段（text 里的 .quad 是跳转表，
//   必须进 __text，跟 .s 一致），0 = 旧行为（text → SECT_CONST）
ls_bit64 g_data_keep_text = 0;
open ls_bit64 as_data_keep_text_set:(ls_bit64)v{ g_data_keep_text = v; return 0; }

// ★ 2026-12-17（S1/S5）：数据伪指令写到「当前段」；text 段不能放数据 → 回落 SECT_CONST
open ls_bit64 data_sect:(){
    or (g_data_keep_text == 1){ return g_cur_sect; };
    or (g_cur_sect == SECT_TEXT){ return SECT_CONST; };
    return g_cur_sect;
}

open ls_bit64 dispatch_dir:(ls_bit64)nargs{
    or (mm:"text"){ g_cur_sect = SECT_TEXT; return 0; };
    or (mm:"globl"){ return dir_globl:; };
    or (mm:"byte"){ ls_bit64 ds1=data_sect:; return dir_int:ds1,1; };
    or (mm:"short"){ ls_bit64 ds2=data_sect:; return dir_int:ds2,2; };
    or (mm:"long"){ ls_bit64 ds3=data_sect:; return dir_int:ds3,4; };
    or (mm:"quad"){ ls_bit64 ds4=data_sect:; return dir_quad:ds4; };
    or (mm:"zero"){ ls_bit64 ds5=data_sect:; return dir_zero:ds5; };
    or (mm:"ascii"){ return dir_str:0; };
    or (mm:"asciz"){ return dir_str:1; };
    or (mm:"section"){ return dir_section:; };   // ★ 2026-12-17（S1）切节
    or (mm:"p2align"){ return dir_p2align:; };   // ★ 2026-12-17（S2）对齐
    or (mm:"label"){ return dir_label:; };       // ★ 2026-12-17（S3）label 点
    or (mm:"org"){ return dir_org:; };           // ★ 2026-12-24：段内偏移定位（C 版 __lsgdata）
    or (mm:"fill"){ return dir_fill:; };         // ★ 2026-12-24：填充 n 字节 val
    // ★ 2026-12-17（S6/T2）：未识别伪指令 → 报错（不再静默 0 字节）
    asm_err:"LSA: unknown directive: ", nm:g_cur_op, nmlen:g_cur_oplen;
    return 0 - 1;
}

// ---------------- ★ 2026-12-17（S1）section 切节 ----------------
//   section:seg:__TEXT, sect:__cstring;   →  g_cur_sect = 对应段号
//   支持 6 节：__text/__cstring/__const/__data/__bss/__proof
open ls_bit64 sect_id_from_name:(ls_bit64)nm,(ls_bit64)nl{
    or (nl == 0){ return 0 - 1; };
    ls_bit64 eq = kstr:nm,nlen:nl,lit:"__text";
    or (eq == 1){ return SECT_TEXT; };
    eq = kstr:nm,nlen:nl,lit:"__cstring";
    or (eq == 1){ return SECT_CSTR; };
    eq = kstr:nm,nlen:nl,lit:"__const";
    or (eq == 1){ return SECT_CONST; };
    eq = kstr:nm,nlen:nl,lit:"__data";
    or (eq == 1){ return SECT_DATA; };
    eq = kstr:nm,nlen:nl,lit:"__bss";
    or (eq == 1){ return SECT_BSS; };
    eq = kstr:nm,nlen:nl,lit:"__proof";
    or (eq == 1){ return SECT_PROOF; };
    // ★ 2026-12-20：__lsfinger（函数体指纹段）
    eq = kstr:nm,nlen:nl,lit:"__lsfinger";
    or (eq == 1){ return SECT_FINGER; };
    // ★ 2026-12-21：__lsgdata（模块级全局数据）
    eq = kstr:nm,nlen:nl,lit:"__lsgdata";
    or (eq == 1){ return SECT_GDATA; };
    // ★ 2026-12-21：__ls_ctor（模块构造器表）
    eq = kstr:nm,nlen:nl,lit:"__ls_ctor";
    or (eq == 1){ return SECT_CTOR; };
    return 0 - 1;
}

open ls_bit64 dir_section:(){
    // 操作数在 JSON 里是 sym（名字）；也接受只有 sect 没有 seg 的情况
    ls_bit64 ak = a_kind_g:;
    ls_bit64 bk = b_kind_g:;
    ls_bit64 nm = 0; ls_bit64 nl = 0;
    or (ak == OK_SYM){ nm = a_sym_g:; nl = a_symlen_g:; };
    or (ak == OK_SYM && bk == OK_SYM){ nm = b_sym_g:; nl = b_symlen_g:; };  // 两个都是时以后者（节名）为准
    or (nm == 0){
        asm_err:"LSA: section 缺少节名: ", nm:g_cur_op, nmlen:g_cur_oplen;
        return 0 - 1;
    };
    ls_bit64 sid = sect_id_from_name:nm, nl:nl;
    or (sid < 0){
        asm_err:"LSA: unknown section: ", nm:nm, nmlen:nl;
        return 0 - 1;
    };
    g_cur_sect = sid;
    return 0;
}

// ---------------- ★ 2026-12-17（S2）p2align ----------------
//   p2align:n:3;  →  当前段对齐到 2^N，填 0
open ls_bit64 dir_p2align:(){
    ls_bit64 ak = a_kind_g:;
    or (ak != OK_IMM){ return 0; };          // 没给参数就什么都不做
    ls_bit64 n = a_imm_g:;
    ls_bit64 align = 1;
    ls_bit64 i = 0;
    loop (; i < n ; ; ;) { align = align * 2; i = i + 1; };
    ls_bit64 cur = 0;
    or (g_cur_sect == SECT_TEXT){ cur = toff:; };   // text 段在 enc 缓冲里
    or (g_cur_sect != SECT_TEXT){ cur = sec_len_g:g_cur_sect; };
    ls_bit64 rem = cur - ((cur / align) * align);
    or (rem == 0){ return 0; };
    ls_bit64 pad = align - rem;
    or (g_cur_sect == SECT_TEXT){
        // ★ 2026-12-17（第7步 R4）：text 段的 p2align 填充改成 NOP（clang 同款）
        //   clang 用多字节 NOP（66 0f 1f 84 00 00 00 00 00 / 0f 1f 40 00 / 66 90 等）
        //   这里按 pad 长度发前缀字节 + NOP 尾（字节数与 clang 等价，反汇编都是 nop）
        nop_fill:pad;
        return 0;
    };
    sec_zero:g_cur_sect, n:pad;
    return 0;
}

// text 段 NOP 填充（pad 字节）。clang 的多字节 NOP 按长度表：
//   1: 90 | 2: 66 90 | 3: 0f 1f 00 | 4: 0f 1f 40 00 | 5: 0f 1f 44 00 00 |
//   6: 66 0f 1f 44 00 00 | 7: 0f 1f 80 00 00 00 00 | 8: 0f 1f 84 00 00 00 00 00 |
//   9: 66 0f 1f 84 00 00 00 00 00 | 10+: 9 字节 + 递归
open ls_bit64 nop_fill:(ls_bit64)pad{
    ls_bit64 left = pad;
    loop (; left > 0 ; ; ;) {
        or (left >= 9){
            e1:102; e1:15; e1:31; e1:132; e1:0; e1:0; e1:0; e1:0; e1:0;
            left = left - 9;
        };
        or (left == 8){
            e1:15; e1:31; e1:132; e1:0; e1:0; e1:0; e1:0; e1:0;
            left = 0;
        };
        or (left == 7){
            e1:15; e1:31; e1:128; e1:0; e1:0; e1:0; e1:0;
            left = 0;
        };
        or (left == 6){
            e1:102; e1:15; e1:31; e1:68; e1:0; e1:0;
            left = 0;
        };
        or (left == 5){
            e1:15; e1:31; e1:68; e1:0; e1:0;
            left = 0;
        };
        or (left == 4){
            e1:15; e1:31; e1:64; e1:0;
            left = 0;
        };
        or (left == 3){
            e1:15; e1:31; e1:0;
            left = 0;
        };
        or (left == 2){
            e1:102; e1:144;
            left = 0;
        };
        or (left == 1){
            e1:144;
            left = 0;
        };
    };
    return 0;
}

// ---------------- ★ 2026-12-17（S3）label ----------------
//   label:name:.L_x;  →  在「当前段」当前偏移处定义符号
//   （text 段偏移用 toff:；其它段用 sec_len_g:）
open ls_bit64 dir_label:(){
    ls_bit64 ak = a_kind_g:;
    or (ak != OK_SYM){
        asm_err:"LSA: label 缺少名字: ", nm:g_cur_op, nmlen:g_cur_oplen;
        return 0 - 1;
    };
    ls_bit64 nm = a_sym_g:; ls_bit64 nl = a_symlen_g:;
    ls_bit64 off = 0;
    or (g_cur_sect == SECT_TEXT){ off = toff:; };
    or (g_cur_sect != SECT_TEXT){ off = sec_len_g:g_cur_sect; };
    sym_define:nm, nlen:nl, sect:g_cur_sect, off:off, globl:0;
    return 0;
}

// globl: 操作数为 sym，标记该符号导出（若未定义先登记）
open ls_bit64 dir_globl:(){
    ls_bit64 ak = a_kind_g:;
    or (ak == OK_SYM){
        ls_bit64 sym = a_sym_g:; ls_bit64 sl = a_symlen_g:;
        ls_bit64 idx = sym_ensure:sym,nlen:sl;
        // 标记 globl：直接 set sym_globl 数组
        sym_mark_globl:idx;
        return 0;
    };
    return 0;
}

// 整数数据：byte/short/long，操作数 imm（或 sym→本段 fixup）
open ls_bit64 dir_int:(ls_bit64)sect,(ls_bit64)sz{
    ls_bit64 ak = a_kind_g:;
    or (ak == OK_IMM){ ls_bit64 iv=a_imm_g:; sec_uint:sect, v:iv, nb:sz; return 0; };
    or (ak == OK_SYM){
        ls_bit64 sym = a_sym_g:; ls_bit64 sl = a_symlen_g:;
        ls_bit64 off = sec_len_g:sect;
        sec_uint:sect, v:0, nb:sz;
        fix_add:sect, off:off, sym:sym, symlen:sl, pcend:(0 - 1), len:sz;   // pcend<0=绝对
        return 0;
    };
    return 0;
}

// quad：A 为 imm/sym；A,B 都为 sym 且 reldiff → A-B 差
// ★ 2026-12-26：.quad A - B 的符号此时还没定义（前向引用）→ 记 pending，asm_finish 时回填
ls_bit64 qp_n;
ls_bit64 qp_sect;
ls_bit64 qp_off;
ls_bit64 qp_sa; ls_bit64 qp_la;
ls_bit64 qp_sb; ls_bit64 qp_lb;
open const ls_bit64 QP_CAP = 4096;

open ls_bit64 quad_reset:(){
    qp_n = 0;
    qp_sect = ls_alloc:(QP_CAP * 8);
    qp_off  = ls_alloc:(QP_CAP * 8);
    qp_sa   = ls_alloc:(QP_CAP * 8);
    qp_la   = ls_alloc:(QP_CAP * 8);
    qp_sb   = ls_alloc:(QP_CAP * 8);
    qp_lb   = ls_alloc:(QP_CAP * 8);
    return 0;
}

open ls_bit64 quad_patch_all:(){
    ls_bit64 k = 0;
    loop (; k < qp_n ; ; ;) {
        ls_bit64 s = ls_plat_load64:(qp_sect + k * 8);
        ls_bit64 off = ls_plat_load64:(qp_off + k * 8);
        ls_bit64 sa = ls_plat_load64:(qp_sa + k * 8);
        ls_bit64 la = ls_plat_load64:(qp_la + k * 8);
        ls_bit64 sb = ls_plat_load64:(qp_sb + k * 8);
        ls_bit64 lb = ls_plat_load64:(qp_lb + k * 8);
        ls_bit64 oka = sym_lookup_def:sa, nlen:la;
        ls_bit64 offa = g_lbl_off;
        ls_bit64 offb = 0;
        ls_bit64 okb = 0;
        or (oka == 1){ okb = sym_lookup_def:sb, nlen:lb; offb = g_lbl_off; };
        or (oka == 1 && okb == 1) {
            ls_bit64 diff = offa - offb;
            ls_bit64 base = sec_buf_g:s;
            ls_bit64 j = 0;
            loop (; j < 8 ; ; ;) {
                ls_bit64 bv = (diff >> (j * 8)) & 255;
                ls_plat_store1:(base + off + j), v:bv;
                j = j + 1;
            };
        };
        k = k + 1;
    };
    return 0;
}

open ls_bit64 dir_quad:(ls_bit64)sect{
    ls_bit64 ak = a_kind_g:;
    ls_bit64 bk = b_kind_g:;
    or (ak == OK_IMM && bk == OK_NONE){
        ls_bit64 iv=a_imm_g:;
        sec_uint:sect, v:iv, nb:8;
        return 0;
    };
    or (ak == OK_SYM && bk == OK_NONE){
        ls_bit64 sym = a_sym_g:; ls_bit64 sl = a_symlen_g:;
        ls_bit64 off = sec_len_g:sect;
        sec_uint:sect, v:0, nb:8;
        fix_add:sect, off:off, sym:sym, symlen:sl, pcend:(0 - 1), len:8;
        return 0;
    };
    // A-B diff（★ 2026-12-17 R3 / SUBTRACTOR 对）
    //   - 两边都已定义且同段 → 直接算 offA - offB 写 8 字节（最常见，无需 reloc）
    //   - 否则 → 两条配对 reloc（clang 约定：SUBTRACTOR 在前、UNSIGNED 在后，同地址）
    //     SUBTRACTOR 指 B（减数）、UNSIGNED 指 A（被减数）→ 值 = A - B + addend
    or (ak == OK_SYM && bk == OK_SYM){
        ls_bit64 sa = a_sym_g:; ls_bit64 la = a_symlen_g:;
        ls_bit64 sb = b_sym_g:; ls_bit64 lb = b_symlen_g:;
        ls_bit64 oka = sym_lookup_def:sa, nlen:la;
        ls_bit64 offa = g_lbl_off;
        ls_bit64 seca = g_lbl_sect;
        ls_bit64 okb = sym_lookup_def:sb, nlen:lb;
        ls_bit64 offb = g_lbl_off;
        ls_bit64 secb = g_lbl_sect;
        or (oka == 1 && okb == 1 && seca == secb){
            ls_bit64 diff = offa - offb;
            sec_uint:sect, v:diff, nb:8;
            return 0;
        };
        // ★ 2026-12-26：两符号未定义（前向引用）→ 写 0 占位 + 记 pending，asm_finish 回填 diff
        //   （原来发 SUBTRACTOR/UNSIGNED 两条 reloc，ld 要求 r_extern=1，同节本地符号做不了）
        ls_bit64 off2 = sec_len_g:sect;
        sec_uint:sect, v:0, nb:8;
        ls_bit64 qk = qp_n;
        ls_plat_store64:(qp_sect + qk * 8), v:sect;
        ls_plat_store64:(qp_off + qk * 8), v:off2;
        ls_plat_store64:(qp_sa + qk * 8), v:sa;
        ls_plat_store64:(qp_la + qk * 8), v:la;
        ls_plat_store64:(qp_sb + qk * 8), v:sb;
        ls_plat_store64:(qp_lb + qk * 8), v:lb;
        qp_n = qk + 1;
        return 0;
    };
    return 0;
}

open ls_bit64 dir_zero:(ls_bit64)sect{
    ls_bit64 ak = a_kind_g:;
    or (ak == OK_IMM){ ls_bit64 iv=a_imm_g:; sec_zero:sect, n:iv; return 0; };
    return 0;
}

// ★ 2026-12-24：.org <off> —— 把当前段偏移设到 off（不足补零）
//   C 版 codegen 的 __lsgdata 段按 offset 绝对定位（.org 8 / .org 16 …）
open ls_bit64 dir_org:(){
    ls_bit64 ak = a_kind_g:;
    or (ak != OK_IMM){ return 0; };
    ls_bit64 want = a_imm_g:;
    ls_bit64 sect = g_cur_sect;
    or (sect == SECT_TEXT){
        // text 段用 enc 缓冲（toff），C 版 .org 只出现在数据段 → 这里只兜底
        ls_bit64 cur0 = toff:;
        or (want > cur0){ ls_bit64 pad0 = want - cur0; nop_fill:pad0; };
        return 0;
    };
    ls_bit64 cur = sec_len_g:sect;
    or (want > cur){
        ls_bit64 pad1 = want - cur;
        sec_zero:sect, n:pad1;
    };
    return 0;
}

// ★ 2026-12-24：.fill <nbytes>, <val> —— 填 nbytes 个 val 字节（C 版：.fill 8, 1, 0x53）
open ls_bit64 dir_fill:(){
    ls_bit64 ak = a_kind_g:;
    ls_bit64 bk = b_kind_g:;
    or (ak != OK_IMM){ return 0; };
    ls_bit64 nbytes = a_imm_g:;
    ls_bit64 val = 0;
    or (bk == OK_IMM){ val = b_imm_g:; };
    ls_bit64 bytv = val & 255;
    ls_bit64 sect = data_sect:;
    ls_bit64 i = 0;
    loop (; i < nbytes ; ; ;) {
        sec_byte:sect, v:bytv;
        i = i + 1;
    };
    return 0;
}

// ascii/asciz：a 为 sym（字符串文本，a_symlen 为长度）
open ls_bit64 dir_str:(ls_bit64)nul{
    ls_bit64 ak = a_kind_g:;
    or (ak == OK_SYM){
        ls_bit64 sp = a_sym_g:; ls_bit64 sl = a_symlen_g:;
        // ★ 2026-12-19（S4）：写 section 切到的当前段（text 不能放数据 → 回落 SECT_CONST，与 data_sect 同规则）
        ls_bit64 ds = data_sect:;
        sec_raw:ds, src:sp, n:sl;
        or (nul == 1){ sec_byte:ds, v:0; };
        return 0;
    };
    return 0;
}

// 装配初始化：重置段/重定位/符号/fixup，并把编码器缓冲指向 text 段
open ls_bit64 asm_setup:(){
    sec_reset:;
    reloc_reset:;
    sym_reset:;
    fix_reset:;
    g_cur_sect = SECT_TEXT;
    ls_bit64 tb = sec_buf_g:SECT_TEXT;
    enc_reset:tb;
    loop_reset:;
    quad_reset:;
    return 0;
}

open ls_bit64 asm_finish:(){
    // 同步 text 段长度
    ls_bit64 wp=enc_pos:;
    sec_sync_text:wp;
    // 回填 loop 的 rel8（label 已全部定义）
    loop_patch_all:;
    // ★ 2026-12-26：回填 .quad A - B 的 pending diff
    quad_patch_all:;
    // 回填本地 fixup（未定义转外部 reloc）
    fix_apply:;
    return 0;
}

open ls_bit64 pk_scale_g:(){ return pk_scale; }
open ls_bit64 pk_is_mem_g:(){ return pk_is_mem; }

// ============================================================
// ★ 2026-12-20：raw 指令（反引号原样汇编文本）
//   JSON: { "op":"raw", "kind":"raw", "text":"movq $42, %rax", ... }
//   契约 §4.5：LSA 侧解析 AT&T 文本 → 走已有的 dispatch_op 编码
//   （之前 unknown mnemonic: raw → 解码失败，与 C 版 JSON 不兼容）
// ============================================================

// raw 文本游标（用全局，连山无外传指针）
ls_bit64 g_rtp;
ls_bit64 g_rtlen;

// 跳空白（含 tab / CR / LF）
open ls_bit64 raw_skip_ws:(){
    loop (; ; ; ;) {
        ls_bit64 c = ls_plat_load1:g_rtp;
        or (c == 32){ g_rtp = g_rtp + 1; };
        or (c == 9){ g_rtp = g_rtp + 1; };
        or (c == 10){ g_rtp = g_rtp + 1; };
        or (c == 13){ g_rtp = g_rtp + 1; };
        or (c != 32 && c != 9 && c != 10 && c != 13){ return 0; };
    };
    return 0;
}

// 读一个 token 到 outbuf（最多 maxn 字节，NUL 结尾）。终止于空白 / 逗号 / '(' / ')' / NUL
// 返回长度（0 = 空）
open ls_bit64 raw_tok:(ls_bit64)out,(ls_bit64)maxn{
    raw_skip_ws:;
    ls_bit64 w = 0;
    loop (; ; ; ;) {
        ls_bit64 c = ls_plat_load1:g_rtp;
        or (c == 0){ loopStop; };
        or (c == 32){ loopStop; };
        or (c == 9){ loopStop; };
        or (c == 10){ loopStop; };
        or (c == 13){ loopStop; };
        or (c == 44){ loopStop; };
        or (c == 40){ loopStop; };
        or (c == 41){ loopStop; };
        or (w >= maxn){ loopStop; };
        ls_plat_store1:(out + w), v:c;
        w = w + 1;
        g_rtp = g_rtp + 1;
    };
    ls_plat_store1:(out + w), v:0;
    return w;
}

// 解析十进制/十六进制整数（可带 - 号）
// 返回 1=成功 0=失败，值写入 g_rt_int
ls_bit64 g_rt_int;
open ls_bit64 raw_parse_int:(ls_bit64)sp,(ls_bit64)sn{
    ls_bit64 i = 0; ls_bit64 neg = 0; ls_bit64 v = 0; ls_bit64 any = 0;
    or (sn == 0){ return 0; };
    ls_bit64 c0 = ls_plat_load1:sp;
    or (c0 == 45){ neg = 1; i = 1; };
    // 0x 十六进制
    or (i + 1 < sn){
        ls_bit64 h0 = ls_plat_load1:(sp + i);
        ls_bit64 h1 = ls_plat_load1:(sp + i + 1);
        or (h0 == 48 && (h1 == 120 || h1 == 88)){
            i = i + 2;
            loop (; i < sn ; ; ;) {
                ls_bit64 pc = ls_plat_load1:(sp + i);
                ls_bit64 d = 0;
                or (pc >= 48 && pc <= 57){ d = pc - 48; };
                or (pc >= 97 && pc <= 102){ d = pc - 87; };
                or (pc >= 65 && pc <= 70){ d = pc - 55; };
                or (pc < 48 || (pc > 57 && pc < 65) || (pc > 70 && pc < 97) || pc > 102){ loopStop; };
                v = v * 16 + d; any = 1;
                i = i + 1;
            };
            or (any == 0){ return 0; };
            or (neg == 1){ v = 0 - v; };
            g_rt_int = v;
            return 1;
        };
    };
    loop (; i < sn ; ; ;) {
        ls_bit64 qc = ls_plat_load1:(sp + i);
        or (qc < 48){ loopStop; };
        or (qc > 57){ loopStop; };
        v = v * 10 + (qc - 48); any = 1;
        i = i + 1;
    };
    or (any == 0){ return 0; };
    or (i != sn){ return 0; };
    or (neg == 1){ v = 0 - v; };
    g_rt_int = v;
    return 1;
}

// raw 操作数解析：把 token 写到 pending（pk_*），不直接 commit
//   %reg / $imm / sym / disp(%base) / (%base) / sym(%rip)
// 返回 1=成功
open ls_bit64 raw_read_operand:(){
    raw_skip_ws:;
    pend_reset:;
    ls_bit64 c = ls_plat_load1:g_rtp;
    or (c == 0){ return 0; };
    // $imm
    or (c == 36){
        g_rtp = g_rtp + 1;
        ls_bit64 ob = ls_alloc:256;
        ls_bit64 n = raw_tok:ob,maxn:250;
        or (n == 0){ return 0; };
        ls_bit64 ok = raw_parse_int:ob,sn:n;
        or (ok == 0){ return 0; };
        pk_kind = 2; pk_imm = g_rt_int;
        return 1;
    };
    // ★ 2026-12-20：裸内存操作数 (%rax) / (%rip)：没有 disp 前缀
    or (c == 40){
        g_rtp = g_rtp + 1;   // consume '('
        pk_is_mem = 1; pk_kind = 4; pk_disp = 0;
        ls_bit64 bb0 = ls_alloc:64;
        ls_bit64 bn0 = raw_tok:bb0,maxn:60;
        ls_bit64 off00 = 0;
        ls_bit64 bc00 = 0;
        or (bn0 > 0){ bc00 = ls_plat_load1:bb0; };
        or (bc00 == 37){ off00 = 1; };
        or (bn0 > 0){
            ls_bit64 named0 = bb0 + off00;
            ls_bit64 namlen0 = bn0 - off00;
            ls_plat_store1:(named0 + namlen0), v:0;
            reg_lookup64:named0;
            ls_bit64 rok0 = reg_last_ok:;
            or (rok0 == 1){ ls_bit64 rnum0 = reg_last_num:; pk_base = rnum0; };
            ls_bit64 isrip0 = reg_eqli:named0,lit:"rip";
            or (isrip0 == 1){ pk_base = NO_REG; pk_index = NO_REG; };
        };
        ls_bit64 cc0 = ls_plat_load1:g_rtp;
        or (cc0 == 41){ g_rtp = g_rtp + 1; };
        return 1;
    };
    // 以 % 开头的单寄存器
    or (c == 37){
        g_rtp = g_rtp + 1;
        ls_bit64 rb = ls_alloc:64;
        ls_bit64 rn = raw_tok:rb,maxn:60;
        or (rn == 0){ return 0; };
        ls_plat_store1:(rb + rn), v:0;
        pk_kind = 1; pk_name = rb; pk_namelen = rn;
        return 1;
    };
    // 解析一段 sym 或 disp
    ls_bit64 tb = ls_alloc:256;
    ls_bit64 tn = raw_tok:tb,maxn:250;
    or (tn == 0){ return 0; };
    ls_bit64 nc = ls_plat_load1:g_rtp;
    // 后面跟 '(' → 内存操作数
    or (nc == 40){
        g_rtp = g_rtp + 1;   // consume '('
        // disp：如果 token 能解析成整数 → pk_disp；否则 sym 前缀
        ls_bit64 isint = raw_parse_int:tb,sn:tn;
        or (isint == 1){ pk_disp = g_rt_int; };
        ls_bit64 has_sym = 0;
        or (isint == 0){ pk_name = tb; pk_namelen = tn; has_sym = 1; };
        pk_is_mem = 1; pk_kind = 4;
        // 括号内：base 或 %rip
        ls_bit64 bb = ls_alloc:64;
        ls_bit64 bn = raw_tok:bb,maxn:60;
        ls_bit64 off0 = 0;
        ls_bit64 bc0 = 0;
        or (bn > 0){ bc0 = ls_plat_load1:bb; };
        or (bc0 == 37){ off0 = 1; };
        or (bc0 != 37){ off0 = 0; };
        ls_bit64 isrip0b = 0;
        or (bn > 0){
            ls_bit64 named = bb + off0;
            ls_bit64 namlen = bn - off0;
            ls_plat_store1:(named + namlen), v:0;
            reg_lookup64:named;
            ls_bit64 rok = reg_last_ok:;
            or (rok == 1){ ls_bit64 rnum = reg_last_num:; pk_base = rnum; };
            // %rip 特判：reg_lookup 把 rip 当 rbp 编号，改用 pk_is_mem+rip 由上层处理
            ls_bit64 isrip = reg_eqli:named,lit:"rip";
            or (isrip == 1){ pk_base = NO_REG; pk_index = NO_REG; isrip0b = 1; };
        };
        // 吃掉 ')'
        ls_bit64 cc = ls_plat_load1:g_rtp;
        or (cc == 41){ g_rtp = g_rtp + 1; };
        // ★ 2026-12-20：sym(%rip) → 当作 sym 操作数（do_lea 的 OK_SYM 分支会发 RIP 相对 fixup）
        or (isrip0b == 1 && has_sym == 1){
            pk_kind = 3; pk_is_mem = 0;
            return 1;
        };
        return 1;
    };
    // 纯符号（非 mem）
    pk_kind = 3; pk_name = tb; pk_namelen = tn;
    return 1;
}

// raw 指令分派：把 text 解析成 mnemonic + 操作数 → 调用 dispatch_op
open ls_bit64 dispatch_raw:(ls_bit64)nargs{
    ls_bit64 sp = g_raw_text;
    ls_bit64 sl = g_raw_textlen;
    or (sp == 0 || sl == 0){
        asm_err:"LSA: raw 指令缺少 text: ", nm:g_cur_op, nmlen:g_cur_oplen;
        return 0 - 1;
    };
    g_rtp = sp; g_rtlen = sl;
    // 读助记符（写到临时缓冲，并设 g_cur_op 供 mm() 比较）
    ls_bit64 mb = ls_alloc:64;
    ls_bit64 mn = raw_tok:mb,maxn:60;
    or (mn == 0){
        asm_err:"LSA: raw 文本无内容: ", nm:sp, nmlen:sl;
        return 0 - 1;
    };
    g_cur_op = mb; g_cur_oplen = mn;
    // ★ 2026-12-24：.s 文本路也要保证 text 段余量（否则超过 64KB 就写越界 —— 会踩到 rel_sym 等表）
    ls_bit64 rbase0 = sec_buf_g:SECT_TEXT;
    ls_bit64 rtl = (enc_pos:) - rbase0;
    ls_bit64 rneed = rtl + 64;
    ls_bit64 rcap = sec_cap_g:SECT_TEXT;
    or (rneed > rcap){
        ls_bit64 oldbase = sec_buf_g:SECT_TEXT;
        ls_bit64 roff = (enc_pos:) - oldbase;
        sec_grow:SECT_TEXT, need:rneed;
        ls_bit64 rnb = sec_buf_g:SECT_TEXT;
        enc_rebase:rnb, off:roff;
    };
    clear_ow:;                       // ★ 2026-12-21：.s 文本入口也要复位位宽（原来只有 JSON 的 decode_inst 清，movl 后 mov 会残留 ow=4）
    // 解析 0~3 个操作数（AT&T 顺序：源在左，目在右；JSON 侧 A=args[0] 即第一个）
    ls_bit64 oc = 0;
    loop (; ; ; ;) {
        raw_skip_ws:;
        ls_bit64 c = ls_plat_load1:g_rtp;
        or (c == 0){ loopStop; };
        or (c == 44){ g_rtp = g_rtp + 1; };
        or (c != 44){
            ls_bit64 ok = raw_read_operand:;
            or (ok == 0){ loopStop; };
            commit_operand:oc;
            oc = oc + 1;
            or (oc >= 4){ loopStop; };
        };
    };
    // ★ 2026-12-20：AT&T 尾巴后缀回退（retq/leaveq/nopw... 表里没有）
    //   如果查表失败，且助记符末位是 q/l/w/b，则去尾再试一次
    ls_bit64 eb = asm_err_n:;
    g_err_mute = 1;
    ls_bit64 rc = dispatch_op:oc;
    g_err_mute = 0;
    ls_bit64 ea = asm_err_n:;
    ls_bit64 didfb = 0;
    or (ea > eb && mn >= 2){
        ls_bit64 lc = ls_plat_load1:(mb + mn - 1);
        ls_bit64 isq = 0;
        or (lc == 113 || lc == 108 || lc == 119 || lc == 98){ isq = 1; };
        or (isq == 1){
            ls_plat_store1:(mb + mn - 1), v:0;
            g_cur_op = mb; g_cur_oplen = mn - 1;
            g_err_n = eb;       // 抹掉静默探测的计数，重试（这次正常报错）
            didfb = 1;
            rc = dispatch_op:oc;
        };
    };
    // 静默探测失败且没触发回退 → 把原来的错误名重新报出来
    or (didfb == 0 && ea > eb){
        asm_err:"LSA: unknown mnemonic: ", nm:mb, nmlen:mn;
    };
    return rc;
}

// ============================================================
// ★ 2026-12-20：给 as_ls（.ls 直接入口）用的 setter
//   as_decode 的 g_fn_name / g_raw_text 等是模块级变量（未 open），
//   其它模块不能直接写 → 从这组 open 函数转一手。
// ============================================================
open ls_bit64 as_fn_set:(ls_bit64)np,(ls_bit64)nl,(ls_bit64)exp{
    g_fn_name = np; g_fn_namelen = nl; g_fn_exported = exp;
    return 0;
}
// ★ 2026-12-23（定案 K）：.lsa 路线把函数体的 body_hash 传进来
open ls_bit64 as_fn_hash_set:(ls_bit64)hv{
    g_fn_hash = hv;
    return 0;
}
open ls_bit64 as_raw_set:(ls_bit64)p,(ls_bit64)l{
    g_raw_text = p; g_raw_textlen = l;
    return 0;
}
open ls_bit64 as_kind_raw_set:(ls_bit64)v{
    g_cur_kind_raw = v; g_cur_kind_dir = 0;
    return 0;
}
open ls_bit64 as_sect_set:(ls_bit64)s{
    g_cur_sect = s;
    return 0;
}
open ls_bit64 as_cur_op_set:(ls_bit64)np,(ls_bit64)nl{
    g_cur_op = np; g_cur_oplen = nl;
    return 0;
}

open ls_bit64 as_kind_dir_set:(ls_bit64)v{
    g_cur_kind_dir = v; g_cur_kind_raw = 0;
    return 0;
}
// ★ 2026-12-23（管道路线）：把 AsInst 的一条操作数（10 槽）灌进编码器的 A/B 槽
//   slot 0=A 1=B；ops 布局（与 as_lower.ls §头注释一致）：
//   +0 kind(1=REG 2=IMM 3=SYM 4=MEM) +1 imm +2 sym_ptr +3 sym_len
//   +4 base +5 index +6 scale +7 disp +8 rip_ptr +9 rip_len
// ★ 2026-12-23（管道路线）：局部 `*o[] = op` 在本编译器里会被误编成
//   movq $_lexer_token_kind_name（见 rq2 探针）→ 改成逐槽 ls_plat_load64 读
open ls_bit64 lsa_set_operand:(ls_bit64)op,(ls_bit64)slot{
    ls_bit64 kd = ls_plat_load64:op;
    ls_bit64 v1 = ls_plat_load64:(op + 8);
    ls_bit64 nm = ls_plat_load64:(op + 16);
    ls_bit64 sl = ls_plat_load64:(op + 24);
    ls_bit64 b0 = ls_plat_load64:(op + 32);
    ls_bit64 i0 = ls_plat_load64:(op + 40);
    ls_bit64 s0 = ls_plat_load64:(op + 48);
    ls_bit64 d0 = ls_plat_load64:(op + 56);
    or (kd == 1){
        // ★ 2026-12-23：操作数名字指针不保证 NUL 结尾（指向源码切片），
        //   先按长度拷成 NUL 结尾串再查寄存器表（reg_eqli 需要 NUL 收尾）。
        ls_bit64 nb = ls_alloc:32;
        ls_bit64 ci = 0;
        loop (; ci < sl ; ; ;) {
            ls_bit64 cch = ls_plat_load1:(nm + ci);
            ls_plat_store1:(nb + ci), v:cch;
            ci = ci + 1;
        };
        ls_plat_store1:(nb + sl), v:0;
        reg_lookup64:nb;
        or (slot == 0){
            seta_reg:;
            return 0;
        };
        setb_reg:;
        return 0;
    };
    or (kd == 2){
        or (slot == 0){ seta_imm:v1; };
        or (slot == 1){ setb_imm:v1; };
        return 0;
    };
    or (kd == 3){
        or (slot == 0){ seta_sym2:nm, slen:sl; };
        or (slot == 1){ setb_sym2:nm, slen:sl; };
        return 0;
    };
    or (kd == 4){
        // ★ 2026-12-26：mem 带 sym（o[8]/o[9]）→ 折成 OK_SYM（RIP 相对），
        //   与 JSON 路的 pk_kind=3（lea sym(%rip)）一致。否则 sym 丢失 →
        //   lea:a:mem:sym:Lstr_0 会编成 leaq _main_f（自引用）。
        ls_bit64 msyp = ls_plat_load64:(op + 64);
        ls_bit64 msyl = ls_plat_load64:(op + 72);
        or (msyp != 0){
            or (slot == 0){ seta_sym2:msyp, slen:msyl; };
            or (slot == 1){ setb_sym2:msyp, slen:msyl; };
            return 0;
        };
        or (slot == 0){ seta_mem:b0, i0, s0, d0; };
        or (slot == 1){ setb_mem:b0, i0, s0, d0; };
        return 0;
    };
    return 0;
}

// ★ 2026-12-23（定案 J）：给 .lsa 管道入口设置模块名（影响 _<module>_<func> 符号名）
open ls_bit64 as_module_set:(ls_bit64)np,(ls_bit64)nl{
    g_module_ptr = np; g_module_len = nl;
    return 0;
}
