module as_enc;
import ls_platform;
import as_reg;

// ============================================================
// LSA 编码核心 x86_64：REX / ModRM / SIB / 立即数 + 机器码字节输出
//
// 全局输出缓冲（arena 分配），g_op = 写指针，g_op_base = 起点。
// 调用 as_enc_reset(base) 设定缓冲起点。
//
// 约定操作数结构（与编译器 libls_platform.json 对齐）：
//   用寄存器表 as_reg 解析寄存器名。
//   本模块只处理「已解析好的操作数」——即调用方先把 JSON operand 解成：
//     op_kind: 0=none 1=reg 2=imm 3=sym 4=mem
//     op_reg(编号) op_w(位宽) op_cls(GPR/XMM) op_imm(立即数) op_sym(符号名 ptr)
//     op_base/op_index/op_scale/op_disp/op_rip
// ============================================================

extern ls_bit64 ls_alloc:(ls_bit64)n;

// ---------- 输出缓冲 ----------
ls_bit64 g_op;          // 当前写指针
ls_bit64 g_op_base;     // 缓冲起点

open ls_bit64 enc_reset:(ls_bit64)base{
    g_op_base = base;
    g_op = base;
    return 0;
}

// ★ 2026-12-19（P4）：段缓冲扩容后（sec_grow 换了 buf 地址），编码器指针要跟着挪。
//   传入新 buf 起点 + 当前已写偏移（oldpos - oldbase），重置 g_op_base/g_op。
open ls_bit64 enc_rebase:(ls_bit64)newbase, off:(ls_bit64)off{
    g_op_base = newbase;
    g_op = newbase + off;
    return 0;
}

open ls_bit64 e1:(ls_bit64)b{
    ls_plat_store1:g_op,v:b;
    g_op = g_op + 1;
    return 0;
}

// 小端写 4 字节
open ls_bit64 e4:(ls_bit64)v{
    e1:(v & 255);
    e1:((v >> 8) & 255);
    e1:((v >> 16) & 255);
    e1:((v >> 24) & 255);
    return 0;
}

// 小端写 8 字节
open ls_bit64 e8:(ls_bit64)v{
    e1:(v & 255);
    e1:((v >> 8) & 255);
    e1:((v >> 16) & 255);
    e1:((v >> 24) & 255);
    e1:((v >> 32) & 255);
    e1:((v >> 40) & 255);
    e1:((v >> 48) & 255);
    e1:((v >> 56) & 255);
    return 0;
}

// 写符号重定位占位（4 字节 0，实际地址靠重定位表——这里先占位，
// 由调用方记录 {offset, sym, type}）
open ls_bit64 e4_reloc:(){
    e4:0;
    return 0;
}

// ---------- REX 前缀 ----------
// rex = g_rex_w<<3 | R<<2 | X<<1 | B
open ls_bit64 enc_rex:(ls_bit64)w, r:(ls_bit64)rbit, x:(ls_bit64)xbit, b:(ls_bit64)bbit{
    or (w == 0 && rbit == 0 && xbit == 0 && bbit == 0){ return 0; };  // 不需要 REX
    ls_bit64 v = 64 + (w << 3) + (rbit << 2) + (xbit << 1) + bbit;
    e1:v;
    return 0;
}

// ModRM：mod<<6 | reg<<3 | rm
open ls_bit64 enc_modrm:(ls_bit64)mod, reg:(ls_bit64)reg, rm:(ls_bit64)rm{
    ls_bit64 v = (mod << 6) + ((reg & 7) << 3) + (rm & 7);
    e1:v;
    return 0;
}

// SIB：scale<<6 | index<<3 | base
open ls_bit64 enc_sib:(ls_bit64)scale, index:(ls_bit64)idx, base:(ls_bit64)bs{
    // scale: 0=1,1=2,2=4,3=8 ；调用方传字节数 1/2/4/8
    ls_bit64 sc = 0;
    or (scale == 2){ sc = 1; };
    or (scale == 4){ sc = 2; };
    or (scale == 8){ sc = 3; };
    ls_bit64 v = (sc << 6) + ((idx & 7) << 3) + (bs & 7);
    e1:v;
    return 0;
}

// ============================================================
// 操作数模型（解析后）
//   op_kind: 0=none 1=reg 2=imm 3=sym 4=mem
// ============================================================
open const ls_bit64 OK_NONE = 0;
open const ls_bit64 OK_REG  = 1;
open const ls_bit64 OK_IMM  = 2;
open const ls_bit64 OK_SYM  = 3;
open const ls_bit64 OK_MEM  = 4;

// 当前指令的两个操作数（全局）
ls_bit64 a_kind; ls_bit64 a_reg; ls_bit64 a_w; ls_bit64 a_cls; ls_bit64 a_imm; ls_bit64 a_sym;
ls_bit64 b_kind; ls_bit64 b_reg; ls_bit64 b_w; ls_bit64 b_cls; ls_bit64 b_imm; ls_bit64 b_sym;
ls_bit64 a_rex8; ls_bit64 b_rex8;   // 8 位寄存器编码位（0 普通 / 1 需 REX 0x40 / 2 r8b+）
// 指令宽度（0=由操作数推 / 1/2/4/8 字节）；do_mov 等按助记符后缀设置
ls_bit64 g_ow;
// mem 操作数
ls_bit64 m_base; ls_bit64 m_index; ls_bit64 m_scale; ls_bit64 m_disp; ls_bit64 m_rip;
ls_bit64 m_w;   // mem 访问宽度（0/未设=64）

// 设置操作数 A 为寄存器（编号/宽/类已在全局 reg_* 由 reg_lookup 填）
open ls_bit64 seta_reg:(){
    ls_bit64 rn = reg_last_num:; ls_bit64 rw = reg_last_w:; ls_bit64 rc = reg_last_cls:;
    a_kind = OK_REG; a_reg = rn; a_w = rw; a_cls = rc; a_rex8 = reg_last_rex8:;
    return 0;
}
open ls_bit64 setb_reg:(){
    ls_bit64 rn = reg_last_num:; ls_bit64 rw = reg_last_w:; ls_bit64 rc = reg_last_cls:;
    b_kind = OK_REG; b_reg = rn; b_w = rw; b_cls = rc; b_rex8 = reg_last_rex8:;
    return 0;
}
open ls_bit64 seta_imm:(ls_bit64)v{ a_kind = OK_IMM; a_imm = v; return 0; }
open ls_bit64 setb_imm:(ls_bit64)v{ b_kind = OK_IMM; b_imm = v; return 0; }
open ls_bit64 seta_sym:(ls_bit64)s{ a_kind = OK_SYM; a_sym = s; return 0; }
open ls_bit64 setb_sym:(ls_bit64)s{ b_kind = OK_SYM; b_sym = s; return 0; }

// REX.W 是否需要：任一操作数 64 位
open ls_bit64 need_ww:(){
    or (a_kind == OK_REG && a_w == 8){ return 1; };
    or (b_kind == OK_REG && b_w == 8){ return 1; };
    return 0;
}

// ---- 位宽工具 ----
// 当前指令宽度（字节）：取寄存器操作数的宽度，没有寄存器就看 g_ow / m_w
//   0 = 未知（按 8 即 64 位处理）
open ls_bit64 cur_w:(){
    or (g_ow != 0){ return g_ow; };
    or (a_kind == OK_REG){ return a_w; };
    or (b_kind == OK_REG){ return b_w; };
    or (m_w != 0){ return m_w; };
    return 8;
}

// 发指令前缀：16 位需 0x66；REX.W 只在 64 位时置
//   参数 opw = 指令宽度（1/2/4/8）；rb = R 位；xb = X 位；bb = B 位
//   8 位寄存器需 REX 的情形（a_rex8/b_rex8）由调用方换算成 rb/bb 的「要不要发 REX」标志
//   简化：rex_force = 1 表示即便 w/r/x/b 全 0 也要发 0x40（spl/bpl/sil/dil）
open ls_bit64 enc_pref:(ls_bit64)opw, r:(ls_bit64)rbit, x:(ls_bit64)xbit, b:(ls_bit64)bbit, force:(ls_bit64)force{
    or (opw == 2){ e1:102; };                     // 0x66
    ls_bit64 w = 0;
    or (opw == 8){ w = 1; };
    or (w == 1 || rbit != 0 || xbit != 0 || bbit != 0 || force != 0){
        ls_bit64 v = 64 + (w << 3) + (rbit << 2) + (xbit << 1) + bbit;
        e1:v;
    };
    return 0;
}

// 8 位 reg 是否需要 REX（a_rex8/b_rex8 / 编号>=8）
open ls_bit64 reg8_force:(ls_bit64)w,(ls_bit64)rex8,(ls_bit64)num{
    or (w != 1){ return 0; };
    or (rex8 == 1){ return 1; };
    or (rex8 == 2){ return 1; };
    or (num >= 8){ return 1; };
    return 0;
}
open ls_bit64 enc_pos:(){ return g_op; }
open ls_bit64 enc_base:(){ return g_op_base; }

// ---- 指令：mov（a=src(reg字段), b=dst(rm字段)）→ 89 /r ----
//   连山伪函数 mov:a:RAX,b:RCX 对应 AT&T `mov %rax,%rcx` = rcx:=rax
//   → 89 /r：modrm.reg = a(rax=src)，modrm.rm = b(rcx=dst)
//   位宽：64→REX.W 89；32→89；16→66 89；8→88（88 是 byte 形态的 89）
open ls_bit64 enc_mov_rr:(){
    ls_bit64 opw = cur_w:;
    ls_bit64 rbit = 0;
    or (a_reg >= 8){ rbit = 1; };
    ls_bit64 bbit = 0;
    or (b_reg >= 8){ bbit = 1; };
    ls_bit64 force = 0;
    or (opw == 1 && (a_rex8 == 1 || b_rex8 == 1)){ force = 1; };
    enc_pref:opw, r:rbit, x:0, b:bbit, force:force;
    ls_bit64 e1b = 0; or (opw == 1){ e1b = 136; }; or (opw != 1){ e1b = 137; }; e1:e1b;   // 88 (byte) / 89 (word/dword/qword)
    enc_modrm:3, reg:a_reg, rm:b_reg;
    return 0;
}

// ============================================================
// 算术逻辑指令：add/or/adc/sbb/and/sub/xor/cmp
//   reg,r/m 形态：REX.W <op> /r，modrm.reg=reg(表内编号×8+op)，rm=r/m
//   opcode 表（/digit）：add=0 sub=5 and=4 or=1 xor=6 adc=2 sbb=3 cmp=7
//   主 opcode：8x（op r/m,r）——这里用「reg,reg」：8x /r，reg=src(a)，rm=dst(b)
//   立即数形态：81 /digit id（imm32 符号扩展）；83 /digit ib（imm8）
// ============================================================

// group1 reg,reg：op=0..7（见上表），字节 = 0x01 + op*8（byte 形态 0x00 + op*8）
//   a=src(reg字段), b=dst(rm字段)
open ls_bit64 enc_grp1_rr:(ls_bit64)op{
    ls_bit64 opw = cur_w:;
    ls_bit64 rbit = 0;
    or (a_reg >= 8){ rbit = 1; };
    ls_bit64 bbit = 0;
    or (b_reg >= 8){ bbit = 1; };
    ls_bit64 force = 0;
    or (opw == 1 && (a_rex8 == 1 || b_rex8 == 1)){ force = 1; };
    enc_pref:opw, r:rbit, x:0, b:bbit, force:force;
    ls_bit64 e1b = 0; or (opw == 1){ e1b = (0 + op * 8); }; or (opw != 1){ e1b = (1 + op * 8); }; e1:e1b;
    enc_modrm:3, reg:a_reg, rm:b_reg;
    return 0;
}

// group1 r/m,imm（dst=b 寄存器）：81 /digit id；imm8 可容 → 83 /digit ib
//   dst 在 rm 字段；imm 32 位
open ls_bit64 enc_grp1_ri:(ls_bit64)op, imm:(ls_bit64)iv{
    ls_bit64 opw = cur_w:;
    ls_bit64 bbit = 0;
    or (b_reg >= 8){ bbit = 1; };
    ls_bit64 force = 0;
    or (opw == 1 && b_rex8 == 1){ force = 1; };
    // imm8 可容？用无符号回绕：(-128..127) → (iv + 128) <= 255
    ls_bit64 is8 = 0;
    ls_bit64 sh = iv + 128;
    or (sh <= 255){ is8 = 1; };
    or (opw == 1){ is8 = 1; };   // 8 位操作数立即数就是 1 字节
    // ★ 2026-12-17（第6步）：累加器短形（clang 同款）
    //   b_reg==0 (AL/AX/EAX/RAX) 时 clang 用 04+op*8 / 05+op*8：
    //     opw=1: 04+op*8 ib（总是）
    //     opw=2: 66 05+op*8 iw
    //     opw=4: 05+op*8 id
    //     opw=8: 48 05+op*8 id（is8 时 clang 仍走 83 而不是短形！）
    //   ⚠️ is8 时不走短形 —— 实测 clang: addq $5,%rax → 48 83 c0 05
    or (b_reg == 0 && opw == 1){
        e1:(4 + op * 8);
        e1:(iv & 255);
        return 0;
    };
    or (b_reg == 0 && is8 == 0){
        or (opw == 1){
            e1:(4 + op * 8);
            e1:(iv & 255);
            return 0;
        };
        or (opw == 2){
            e1:102;
            e1:(5 + op * 8);
            e1:(iv & 255); e1:((iv >> 8) & 255);
            return 0;
        };
        // 32 位：无 REX
        or (opw == 4){
            e1:(5 + op * 8);
            e4:iv;
            return 0;
        };
        // 64 位：REX.W + 05+op*8 + id
        enc_pref:opw, r:0, x:0, b:0, force:0;
        e1:(5 + op * 8);
        e4:iv;
        return 0;
    };
    enc_pref:opw, r:0, x:0, b:bbit, force:force;
    or (is8 == 1){
        ls_bit64 e1b = 0; or (opw == 1){ e1b = 128; }; or (opw != 1){ e1b = 131; }; e1:e1b;
        enc_modrm:3, reg:op, rm:b_reg;
        e1:(iv & 255);
        return 0;
    };
    or (opw == 2){
        e1:129;            // 66 81 /digit iw
        enc_modrm:3, reg:op, rm:b_reg;
        e1:(iv & 255); e1:((iv >> 8) & 255);
        return 0;
    };
    e1:129;            // 0x81
    enc_modrm:3, reg:op, rm:b_reg;
    e4:iv;
    return 0;
}

// test r/m,reg：85 /r（reg字段=src a，rm=dst b）无操作方向（test 对称）
//   8 位 → 84 /r
open ls_bit64 enc_test_rr:(){
    ls_bit64 opw = cur_w:;
    ls_bit64 rbit = 0;
    or (a_reg >= 8){ rbit = 1; };
    ls_bit64 bbit = 0;
    or (b_reg >= 8){ bbit = 1; };
    ls_bit64 force = 0;
    or (opw == 1 && (a_rex8 == 1 || b_rex8 == 1)){ force = 1; };
    enc_pref:opw, r:rbit, x:0, b:bbit, force:force;
    ls_bit64 e1b = 0; or (opw == 1){ e1b = 132; }; or (opw != 1){ e1b = 133; }; e1:e1b;   // 84 (byte) / 85
    enc_modrm:3, reg:a_reg, rm:b_reg;
    return 0;
}

// test r/m,imm：F7 /0 id（rm=dst b，reg 字段=0）；8 位 F6 /0 ib
open ls_bit64 enc_test_ri:(ls_bit64)iv{
    ls_bit64 opw = cur_w:;
    ls_bit64 bbit = 0;
    or (b_reg >= 8){ bbit = 1; };
    ls_bit64 force = 0;
    or (opw == 1 && b_rex8 == 1){ force = 1; };
    enc_pref:opw, r:0, x:0, b:bbit, force:force;
    ls_bit64 e1b = 0; or (opw == 1){ e1b = 246; }; or (opw != 1){ e1b = 247; }; e1:e1b;   // F6 (byte) / F7
    enc_modrm:3, reg:0, rm:b_reg;
    or (opw == 1){ e1:(iv & 255); return 0; };
    or (opw == 2){ e1:(iv & 255); e1:((iv >> 8) & 255); return 0; };
    e4:iv;
    return 0;
}

// 把 [base, base+n) 转成大写 hex 写入 out（返回写出的字符数）
open ls_bit64 hex_encode:(ls_bit64)base, n:(ls_bit64)cnt, out:(ls_bit64)obase{
    ls_bit64 i = 0;
    ls_bit64 w = 0;
    loop (; i < cnt ; i = i + 1 ; ;) {
        ls_bit64 v = ls_plat_load1:(base + i);
        ls_bit64 hi = v >> 4;
        ls_bit64 lo = v & 15;
        ls_bit64 hc = hi + 48;
        or (hi > 9){ hc = hi + 55; };
        ls_bit64 lc = lo + 48;
        or (lo > 9){ lc = lo + 55; };
        ls_plat_store1:(obase + w),v:hc; w = w + 1;
        ls_plat_store1:(obase + w),v:lc; w = w + 1;
    };
    ls_plat_store1:(obase + w),v:0;
    return w;
}

// 写字符串字面量到 fd（形参 ls_bit8* 才能收字面量）
extern ls_bit64 ls_plat_write_str:(ls_bit64)fd, s:(ls_bit8 *)s, n:(ls_bit64)n;

// ============================================================
// 立即数 / 栈 / 移位 / 控制流
// ============================================================

// mov r, imm：按目标寄存器位宽选形态
//   64 位：imm 落 int32 → C7 /0 id；否则 B8+r io imm64
//   32 位：B8+r id
//   16 位：66 B8+r iw
//   8 位：B0+r ib
open ls_bit64 enc_mov_ri:(){
    ls_bit64 opw = cur_w:;
    ls_bit64 bbit = 0;
    or (b_reg >= 8){ bbit = 1; };
    ls_bit64 force = 0;
    or (opw == 1 && b_rex8 == 1){ force = 1; };
    ls_bit64 v = a_imm;
    or (opw == 1){                             // 8 位：B0+r ib
        enc_pref:1, r:0, x:0, b:bbit, force:force;
        e1:(176 + (b_reg & 7));   // 0xB0+rb
        e1:(v & 255);
        return 0;
    };
    or (opw == 2){                             // 16 位：66 B8+r iw
        enc_pref:2, r:0, x:0, b:bbit, force:0;
        e1:(184 + (b_reg & 7));
        e1:(v & 255); e1:((v >> 8) & 255);
        return 0;
    };
    or (opw == 4){                             // 32 位：B8+r id
        enc_pref:4, r:0, x:0, b:bbit, force:0;
        e1:(184 + (b_reg & 7));
        e4:v;
        return 0;
    };
    // 64 位
    ls_bit64 fits = 0;
    or (v <= 0x7FFFFFFF){ fits = 1; };
    or (v >= 0xFFFFFFFF80000000){ fits = 1; };
    or (fits == 1){
        enc_pref:8, r:0, x:0, b:bbit, force:0;
        e1:199;            // 0xC7
        enc_modrm:3, reg:0, rm:b_reg;
        e4:v;
        return 0;
    };
    enc_pref:8, r:0, x:0, b:bbit, force:0;
    e1:(184 + (b_reg & 7));   // 0xB8+rd
    e8:v;
    return 0;
}

// push r64：REX.B 50+rd（16 位 66 50+rd）
open ls_bit64 enc_push_r:(){
    // ★ 2026-12-18：a 是 mem → pushq 8(%rbp)（FF /6）
    ls_bit64 ak0 = a_kind_g:;
    or (ak0 == OK_MEM){ enc_push_m:; return 0; };
    // ★ 2026-12-17（第5步）：push imm 支持（前一步是只能 push reg）
    //   imm 值按 a_kind==OK_IMM 判：
    //   - 可容 int8（-128..127）→ 6A ib
    //   - 否则 → 68 id（32 位立即数）
    //   绝对值 > 2^31 的 imm 不支持（clang 对 pushq $imm 也只接受 32 位符号扩展）
    or (a_kind == OK_IMM){
        ls_bit64 iv = a_imm;
        ls_bit64 ok8 = 0;
        or (iv < 128){ ok8 = 1; };
        // 负数（无符号 ls_bit64 高位为 1）: 用符号扩展判 -128..-1
        ls_bit64 neg = 0;
        or (iv > 0x7FFFFFFFFFFFFFFF){ neg = 1; };
        or (neg == 1 && iv >= 0xFFFFFFFFFFFFFF80){ ok8 = 1; };
        or (ok8 == 1){
            e1:106;                 // 6A
            e1:(iv & 255);
            return 0;
        };
        e1:104;                     // 68
        e4:iv;
        return 0;
    };
    ls_bit64 bbit = 0;
    or (a_reg >= 8){ bbit = 1; };
    or (a_w == 2){ e1:102; };
    enc_rex:0, r:0, x:0, b:bbit;
    e1:(80 + (a_reg & 7));    // 0x50+rd
    return 0;
}

// pop r64：REX.B 58+rd（16 位 66 58+rd）
open ls_bit64 enc_pop_r:(){
    // ★ 2026-12-18：a 是 mem → popq 8(%rbp)（8F /0）
    ls_bit64 ak0 = a_kind_g:;
    or (ak0 == OK_MEM){ enc_pop_m:; return 0; };
    ls_bit64 bbit = 0;
    or (a_reg >= 8){ bbit = 1; };
    or (a_w == 2){ e1:102; };
    enc_rex:0, r:0, x:0, b:bbit;
    e1:(88 + (a_reg & 7));    // 0x58+rd
    return 0;
}

// ret  / leave
open ls_bit64 enc_ret:(){ e1:195; return 0; }       // 0xC3
open ls_bit64 enc_leave:(){ e1:201; return 0; }     // 0xC9

// 移位：shl/shr/sar r/m,imm8（C1 /digit ib；byte 形态 C0；16 位 66 C1）
//   digit: shl=4 shr=5 sar=7；dst=b(rm)
open ls_bit64 enc_shift_ri:(ls_bit64)digit, imm:(ls_bit64)iv{
    or (iv == 1){ enc_shift_r1:digit; return 0; };   // clang: imm=1 用 D1 短形
    ls_bit64 opw = cur_w:;
    ls_bit64 bbit = 0;
    or (b_reg >= 8){ bbit = 1; };
    ls_bit64 force = 0;
    or (opw == 1 && b_rex8 == 1){ force = 1; };
    enc_pref:opw, r:0, x:0, b:bbit, force:force;
    ls_bit64 e1b = 0; or (opw == 1){ e1b = 192; }; or (opw != 1){ e1b = 193; }; e1:e1b;   // C0 byte / C1
    enc_modrm:3, reg:digit, rm:b_reg;
    e1:(iv & 255);
    return 0;
}

// 移位 r/m,1（D1 /digit；byte 形态 D0；16 位 66 D1）
open ls_bit64 enc_shift_r1:(ls_bit64)digit{
    ls_bit64 opw = cur_w:;
    ls_bit64 bbit = 0;
    or (b_reg >= 8){ bbit = 1; };
    ls_bit64 force = 0;
    or (opw == 1 && b_rex8 == 1){ force = 1; };
    enc_pref:opw, r:0, x:0, b:bbit, force:force;
    ls_bit64 e1b = 0; or (opw == 1){ e1b = 208; }; or (opw != 1){ e1b = 209; }; e1:e1b;   // D0 byte / D1
    enc_modrm:3, reg:digit, rm:b_reg;
    return 0;
}

// 移位 r/m,%cl（D3 /digit；byte 形态 D2；16 位 66 D3）→ dst=a
//   注意：移位 dst 在 a（do_shift 里判断 a==OK_REG 走这里）
open ls_bit64 enc_shift_cl:(ls_bit64)digit{
    // a=%cl（计数），b=目标寄存器 → dst 在 b
    ls_bit64 opw = cur_w:;
    ls_bit64 bbit = 0;
    or (b_reg >= 8){ bbit = 1; };
    ls_bit64 force = 0;
    or (opw == 1 && b_rex8 == 1){ force = 1; };
    enc_pref:opw, r:0, x:0, b:bbit, force:force;
    ls_bit64 e1b = 0; or (opw == 1){ e1b = 210; }; or (opw != 1){ e1b = 211; }; e1:e1b;
    enc_modrm:3, reg:digit, rm:b_reg;
    return 0;
}

// idiv/div r/m：F7 /7（idiv） /6（div），dst=a；8 位 F6
open ls_bit64 enc_divg:(ls_bit64)digit{
    // ★ 2026-12-18：a 是 mem 时走 mem 版
    ls_bit64 ak = a_kind_g:;
    or (ak == OK_MEM){ enc_grp3_m:digit; return 0; };
    ls_bit64 opw = cur_w:;
    ls_bit64 bbit = 0;
    or (a_reg >= 8){ bbit = 1; };
    ls_bit64 force = 0;
    or (opw == 1 && a_rex8 == 1){ force = 1; };
    enc_pref:opw, r:0, x:0, b:bbit, force:force;
    ls_bit64 e1b = 0; or (opw == 1){ e1b = 246; }; or (opw != 1){ e1b = 247; }; e1:e1b;   // F6 byte / F7
    enc_modrm:3, reg:digit, rm:a_reg;
    return 0;
}

// neg/not/mul/imul(1操作数) r/m：F7 /digit（neg=3 not=2 mul=4 imul=5），dst=a；8 位 F6
open ls_bit64 enc_grp3_r:(ls_bit64)digit{
    // ★ 2026-12-18：a 是 mem 时走 mem 版
    ls_bit64 ak = a_kind_g:;
    or (ak == OK_MEM){ enc_grp3_m:digit; return 0; };
    ls_bit64 opw = cur_w:;
    ls_bit64 bbit = 0;
    or (a_reg >= 8){ bbit = 1; };
    ls_bit64 force = 0;
    or (opw == 1 && a_rex8 == 1){ force = 1; };
    enc_pref:opw, r:0, x:0, b:bbit, force:force;
    ls_bit64 e1b = 0; or (opw == 1){ e1b = 246; }; or (opw != 1){ e1b = 247; }; e1:e1b;   // F6 byte / F7
    enc_modrm:3, reg:digit, rm:a_reg;
    return 0;
}

// inc/dec r/m：FF /0 (inc) /1 (dec)；8 位 FE；dst=a
open ls_bit64 enc_grp5_r:(ls_bit64)digit{
    // ★ 2026-12-18：a 是 mem 时走 mem 版
    ls_bit64 ak = a_kind_g:;
    or (ak == OK_MEM){ enc_grp5_m:digit; return 0; };
    ls_bit64 opw = cur_w:;
    ls_bit64 bbit = 0;
    or (a_reg >= 8){ bbit = 1; };
    ls_bit64 force = 0;
    or (opw == 1 && a_rex8 == 1){ force = 1; };
    enc_pref:opw, r:0, x:0, b:bbit, force:force;
    ls_bit64 e1b = 0; or (opw == 1){ e1b = 254; }; or (opw != 1){ e1b = 255; }; e1:e1b;   // FE byte / FF
    enc_modrm:3, reg:digit, rm:a_reg;
    return 0;
}

// imul r,r（0F AF /r）：reg=dst(b), rm=src(a)；二操作数
open ls_bit64 enc_imul_rr:(){
    ls_bit64 opw = cur_w:;
    ls_bit64 rbit = 0;
    or (b_reg >= 8){ rbit = 1; };
    ls_bit64 bbit = 0;
    or (a_reg >= 8){ bbit = 1; };
    ls_bit64 force = 0;
    or (opw == 1 && (a_rex8 == 1 || b_rex8 == 1)){ force = 1; };
    enc_pref:opw, r:rbit, x:0, b:bbit, force:force;
    e1:15; e1:175;     // 0x0F 0xAF
    enc_modrm:3, reg:b_reg, rm:a_reg;
    return 0;
}

// jmp rel32：E9 + rel32
open ls_bit64 enc_jmp_rel32:(ls_bit64)rel{
    e1:233;            // 0xE9
    e4:rel;
    return 0;
}

// call rel32：E8 + rel32
open ls_bit64 enc_call_rel32:(ls_bit64)rel{
    e1:232;            // 0xE8
    e4:rel;
    return 0;
}

// jcc rel32：0F 80+cc + rel32（cc: e=4 ne=5 l=c le=e g=f ge=d a=7 ae=3 b=2 be=6 s=8 ns=9）
open ls_bit64 enc_jcc_rel32:(ls_bit64)cc, rel:(ls_bit64)rv{
    e1:15;
    e1:(128 + (cc & 15));   // 0x0F 0x8x
    e4:rv;
    return 0;
}

// setcc r/m8：0F 90+cc /0（dst=a，8位寄存器）
//   spl/bpl/sil/dil → 需 REX 0x40；r8b+ → REX.B
open ls_bit64 enc_setcc_r:(ls_bit64)cc{
    // ★ 2026-12-18：a 是 mem → setne (%rbp) = 0F 95 45 00
    ls_bit64 ak0 = a_kind_g:;
    or (ak0 == OK_MEM){ enc_setcc_m:cc; return 0; };
    ls_bit64 bbit = 0;
    or (a_reg >= 8){ bbit = 1; };
    ls_bit64 force = 0;
    or (a_rex8 == 1){ force = 1; };
    enc_pref:1, r:0, x:0, b:bbit, force:force;
    e1:15;
    e1:(144 + (cc & 15));   // 0x0F 0x9x
    enc_modrm:3, reg:0, rm:a_reg;
    return 0;
}

// lea r64, [rip+disp32]（RIP 相对）：REX.W 8D /r，modrm mod=00 r/m=101
//   b=dst(reg字段)，disp32 由调用方给（相对下条指令）
open ls_bit64 enc_lea_rip:(ls_bit64)disp{
    ls_bit64 opw = cur_w:;
    ls_bit64 rbit = 0;
    or (b_reg >= 8){ rbit = 1; };
    ls_bit64 w = 0;
    or (opw == 8){ w = 1; };
    or (opw == 2){ e1:102; };
    or (w == 1 || rbit == 1){
        ls_bit64 rv = 64 + (w << 3) + (rbit << 2);
        e1:rv;
    };
    e1:141;            // 0x8D
    enc_modrm:0, reg:b_reg, rm:5;   // mod=00 r/m=101 = RIP+disp32
    e4:disp;
    return 0;
}

// ============================================================
// 内存操作数编码
//   m_base: 基址寄存器编号（-1=无）；m_index: index 编号（-1=无）
//   m_scale: 1/2/4/8；m_disp: 位移；m_rip: 1 表示 RIP 相对
//   在给定 reg 字段下，发射 ModRM(可能 +SIB) + disp
//   约束：base==rsp(4) 或 rbp(5) 的特殊处理；无 base 用 disp32；有 index 必须 SIB
// 返回 0
// ============================================================
open const ls_bit64 NO_REG = 0 - 1;

open ls_bit64 enc_mem:(ls_bit64)reg_field{
    // 决定 mod：有 disp? 若无 base 且 disp → mod=00 rm=100 SIB(base=101,index) 或 disp32
    // 简化规则（覆盖常见 -8(%rbp)、(%rax)、disp(%rbp,%rcx,8)）：
    ls_bit64 has_base = 0;
    or (m_base != NO_REG){ has_base = 1; };
    ls_bit64 has_index = 0;
    or (m_index != NO_REG){ has_index = 1; };
    ls_bit64 d = m_disp;

    // mod 选择
    ls_bit64 mod = 0;
    ls_bit64 disp_sz = 0;   // 0 无 / 1 disp8 / 4 disp32
    or (has_base == 0){ mod = 0; disp_sz = 4; };            // 无 base → disp32（无论 disp）
    or (has_base == 1){
        or (d == 0 && (m_base & 7) != 5){ mod = 0; disp_sz = 0; };     // (%reg)，rbp 除外
        or (d != 0 || (m_base & 7) == 5){
            // 能塞 disp8 吗？-128..127。用无符号回绕： (d + 128) <= 255
            ls_bit64 dsmall = 0;
            ls_bit64 dsh = d + 128;
            or (dsh <= 255){ dsmall = 1; };
            or (dsmall == 1){ mod = 1; disp_sz = 1; };
            or (dsmall == 0){ mod = 2; disp_sz = 4; };
        };
    };

    // 是否需要 SIB：有 index，或无 base，或 base 低3位==100(rsp/r12)
    ls_bit64 need_sib = 0;
    or (has_index == 1){ need_sib = 1; };
    or (has_base == 0){ need_sib = 1; };
    or (has_base == 1 && (m_base & 7) == 4){ need_sib = 1; };

    ls_bit64 rm = 0;
    or (need_sib == 1){ rm = 4; };
    or (need_sib == 0){ ls_bit64 b3 = m_base & 7; rm = b3; };

    // REX 已在调用方发（需要 B/X 位）；这里只发 modrm/ sib / disp
    enc_modrm:mod, reg:reg_field, rm:rm;

    or (need_sib == 1){
        ls_bit64 idx = 4;   // 无 index 时 index=100(rsp) 表示 none
        or (has_index == 1){ idx = m_index & 7; };
        ls_bit64 bs = 5;   // 无 base 时 base=101
        or (has_base == 1){ bs = m_base & 7; };
        enc_sib:m_scale, index:idx, base:bs;
    };

    or (disp_sz == 1){ e1:(d & 255); };
    or (disp_sz == 4){ e4:d; };
    return 0;
}

// operands 需要 REX.B（base）/ REX.X（index）
open ls_bit64 mem_rex_b:(){
    or (m_base == NO_REG){ return 0; };
    or (m_base >= 8){ return 1; };
    return 0;
}
open ls_bit64 mem_rex_x:(){
    or (m_index == NO_REG){ return 0; };
    or (m_index >= 8){ return 1; };
    return 0;
}

// ---- mov reg, mem：8B /r（reg=dst a，rm=mem）；8 位 8A ----
open ls_bit64 enc_mov_rm:(){
    ls_bit64 opw = cur_w:;
    ls_bit64 rbit = 0;
    or (a_reg >= 8){ rbit = 1; };
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    ls_bit64 force = 0;
    or (opw == 1 && a_rex8 == 1){ force = 1; };
    enc_pref:opw, r:rbit, x:xbit, b:bbit, force:force;
    ls_bit64 e1b = 0; or (opw == 1){ e1b = 138; }; or (opw != 1){ e1b = 139; }; e1:e1b;   // 8A byte / 8B
    enc_mem:a_reg;
    return 0;
}

// ---- mov mem, reg：89 /r（reg=src b，rm=mem）；8 位 88 ----
open ls_bit64 enc_mov_mr:(){
    ls_bit64 opw = cur_w:;
    ls_bit64 rbit = 0;
    or (b_reg >= 8){ rbit = 1; };
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    ls_bit64 force = 0;
    or (opw == 1 && b_rex8 == 1){ force = 1; };
    enc_pref:opw, r:rbit, x:xbit, b:bbit, force:force;
    ls_bit64 e1b = 0; or (opw == 1){ e1b = 136; }; or (opw != 1){ e1b = 137; }; e1:e1b;   // 88 byte / 89
    enc_mem:b_reg;
    return 0;
}

// ---- 设置 mem 操作数（调用方从 JSON 解析后填）----
open ls_bit64 setb_mem:(ls_bit64)base,(ls_bit64)index,(ls_bit64)scale,(ls_bit64)disp{
    b_kind = OK_MEM; m_base = base; m_index = index; m_scale = scale; m_disp = disp; m_rip = 0;
    return 0;
}

// ---- 算术 reg,mem：op r/m,reg 形态 01+op*8（reg=src a，rm=mem）----
//   连山 add:a:RAX, b:mem  → AT&T add %rax,(...) 即 mem := mem + rax
open ls_bit64 enc_grp1_reg_mem:(ls_bit64)op{
    ls_bit64 opw = cur_w:;
    ls_bit64 rbit = 0;
    or (a_reg >= 8){ rbit = 1; };
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    ls_bit64 force = 0;
    or (opw == 1 && a_rex8 == 1){ force = 1; };
    enc_pref:opw, r:rbit, x:xbit, b:bbit, force:force;
    ls_bit64 e1b = 0; or (opw == 1){ e1b = (0 + op * 8); }; or (opw != 1){ e1b = (1 + op * 8); }; e1:e1b;
    enc_mem:a_reg;
    return 0;
}

// ---- 算术 mem,reg：op r, r/m 形态 03+op*8（reg=dst a，rm=mem)—mem 是源----
//   连山 add:a:(mem), b:RAX → mem := RAX + mem 实际是 add (%..),RAX 反了
//   这里按 AT&T add (%mem), %a：a=dst(reg)，mem=src
open ls_bit64 enc_grp1_mem_reg:(ls_bit64)op{
    ls_bit64 opw = cur_w:;
    ls_bit64 rbit = 0;
    or (b_reg >= 8){ rbit = 1; };
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    ls_bit64 force = 0;
    or (opw == 1 && a_rex8 == 1){ force = 1; };
    enc_pref:opw, r:rbit, x:xbit, b:bbit, force:force;
    ls_bit64 e1b = 0; or (opw == 1){ e1b = (2 + op * 8); }; or (opw != 1){ e1b = (3 + op * 8); }; e1:e1b;
    enc_mem:b_reg;
    return 0;
}

// ============================================================
// SSE 两操作数：prefix(0=无, 0x66/0xF2/0xF3) + 0F + opcode + modrm
//   AT&T 序：src=a, dst=b；但 SSE 多数 dst 在 reg 字段、src 在 rm
//   → modrm.reg = b(dst), rm = a(src 寄存器)
//   rex_w：cvtsi2sd/cvttsd2si 需 REX.W(48)
// ============================================================

// SSE reg,reg
open ls_bit64 enc_sse_rr:(ls_bit64)pfx, op:(ls_bit64)opc, w:(ls_bit64)ww{
    or (pfx != 0){ e1:pfx; };
    ls_bit64 rbit = 0;
    or (b_reg >= 8){ rbit = 1; };
    ls_bit64 bbit = 0;
    or (a_reg >= 8){ bbit = 1; };
    // SSE REX：W 位 + R/B，注意 SSE REX 在 0F 之后？不——REX 在 0F 之前、prefix 之后
    or (ww == 1 || rbit == 1 || bbit == 1){
        ls_bit64 rv = 64 + (ww << 3) + (rbit << 2) + bbit;
        e1:rv;
    };
    e1:15;
    e1:opc;
    enc_modrm:3, reg:b_reg, rm:a_reg;
    return 0;
}

// SSE reg,mem：reg=b(dst)，rm=mem(src)
open ls_bit64 enc_sse_rm:(ls_bit64)pfx, op:(ls_bit64)opc, w:(ls_bit64)ww{
    or (pfx != 0){ e1:pfx; };
    ls_bit64 rbit = 0;
    or (b_reg >= 8){ rbit = 1; };
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    or (ww == 1 || rbit == 1 || xbit == 1 || bbit == 1){
        ls_bit64 rv = 64 + (ww << 3) + (rbit << 2) + (xbit << 1) + bbit;
        e1:rv;
    };
    e1:15;
    e1:opc;
    enc_mem:b_reg;
    return 0;
}

// SSE mem,reg：modrm.reg=a(src)，rm=mem(dst)  (如 movsd %xmm0,(%rbp) = 11 opcode)
open ls_bit64 enc_sse_mr:(ls_bit64)pfx, op:(ls_bit64)opc, w:(ls_bit64)ww{
    or (pfx != 0){ e1:pfx; };
    ls_bit64 rbit = 0;
    or (a_reg >= 8){ rbit = 1; };
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    or (ww == 1 || rbit == 1 || xbit == 1 || bbit == 1){
        ls_bit64 rv = 64 + (ww << 3) + (rbit << 2) + (xbit << 1) + bbit;
        e1:rv;
    };
    e1:15;
    e1:opc;
    enc_mem:a_reg;
    return 0;
}

open ls_bit64 seta_mem:(ls_bit64)base,(ls_bit64)index,(ls_bit64)scale,(ls_bit64)disp{
    a_kind = OK_MEM; m_base = base; m_index = index; m_scale = scale; m_disp = disp; m_rip = 0;
    return 0;
}

// ---- 操作数类型 getter（as_decode 分派用）----
open ls_bit64 a_kind_g:(){ return a_kind; }
open ls_bit64 b_kind_g:(){ return b_kind; }
open ls_bit64 enc_e1_dummy:(){ e1:144; return 0; }   // 0x90 nop

open ls_bit64 a_imm_g:(){ return a_imm; }
open ls_bit64 b_imm_g:(){ return b_imm; }   // ★ 2026-12-24：.fill 的填充值走 b_imm
open ls_bit64 set_ow:(ls_bit64)w{ g_ow = w; return 0; }
open ls_bit64 clear_ow:(){ g_ow = 0; return 0; }

// ★ 2026-12-17（S1 期间发现）：每条 inst 开始前清 a/b —— 否则单操作数指令会残留上一条的 b_kind
//   （如 `quad 42` 遇到残留 b_kind=OK_REG → `bk == OK_NONE` 失败 → 静默不写）
open ls_bit64 clear_ab:(){
    a_kind = OK_NONE; b_kind = OK_NONE;
    a_symlen = 0; b_symlen = 0;
    return 0;
}

// mov %a_reg, (mem)  : 89 /r  reg=a rm=mem （a 是源寄存器，mem 是目的）
open ls_bit64 enc_mov_store_a:(){
    ls_bit64 opw = cur_w:;
    ls_bit64 rbit = 0;
    or (a_reg >= 8){ rbit = 1; };
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    ls_bit64 force = 0;
    or (opw == 1 && a_rex8 == 1){ force = 1; };
    enc_pref:opw, r:rbit, x:xbit, b:bbit, force:force;
    ls_bit64 e1b = 0; or (opw == 1){ e1b = 136; }; or (opw != 1){ e1b = 137; }; e1:e1b;   // 88 byte / 89
    enc_mem:a_reg;
    return 0;
}

// mov (mem), %b_reg : 8B /r reg=b rm=mem （b 是目的寄存器，mem 是源）
open ls_bit64 enc_mov_load_b:(){
    ls_bit64 opw = cur_w:;
    ls_bit64 rbit = 0;
    or (b_reg >= 8){ rbit = 1; };
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    ls_bit64 force = 0;
    or (opw == 1 && b_rex8 == 1){ force = 1; };
    enc_pref:opw, r:rbit, x:xbit, b:bbit, force:force;
    ls_bit64 e1b = 0; or (opw == 1){ e1b = 138; }; or (opw != 1){ e1b = 139; }; e1:e1b;   // 8A byte / 8B
    enc_mem:b_reg;
    return 0;
}

// ============================================================
// ★ 2026-12-18（内存操作数补齐）：mem 作为「r/m」目的/源的各种形态
//   这些 encoder 都把 mem 当 rm，寄存器当 reg 字段。
//   REX 的 B/X 来自 mem_rex_b()/mem_rex_x()；reg 字段来自对应操作数编号。
// ============================================================

// group1 mem,imm：81 /digit id 或 83 /digit ib（dst=mem，imm 来自 a）
//   AT&T: addq $5, (%rbp) → 48 83 45 00 05
open ls_bit64 enc_grp1_mi:(ls_bit64)op, imm:(ls_bit64)iv{
    ls_bit64 opw = cur_w:;
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    // imm8 可容？(-128..127) → (iv + 128) <= 255
    ls_bit64 is8 = 0;
    ls_bit64 sh = iv + 128;
    or (sh <= 255){ is8 = 1; };
    or (opw == 1){ is8 = 1; };
    enc_pref:opw, r:0, x:xbit, b:bbit, force:0;
    or (is8 == 1){
        ls_bit64 e1b = 0; or (opw == 1){ e1b = 128; }; or (opw != 1){ e1b = 131; }; e1:e1b;
        enc_mem:op;
        e1:(iv & 255);
        return 0;
    };
    or (opw == 2){
        e1:129;
        enc_mem:op;
        e1:(iv & 255); e1:((iv >> 8) & 255);
        return 0;
    };
    e1:129;
    enc_mem:op;
    e4:iv;
    return 0;
}

// mov mem,imm：C7 /0 id（byte: C6 /0 ib；word: 66 C7 /0 iw 需在调用前发 0x66）
//   注意 opw==8 时 REX.W 已由 enc_pref 发（48 C7 ...）
open ls_bit64 enc_mov_mi:(){
    ls_bit64 opw = cur_w:;
    ls_bit64 iv = a_imm_g:;
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    enc_pref:opw, r:0, x:xbit, b:bbit, force:0;
    ls_bit64 e1b = 0; or (opw == 1){ e1b = 198; }; or (opw != 1){ e1b = 199; }; e1:e1b;
    enc_mem:0;
    or (opw == 1){ e1:(iv & 255); return 0; };
    or (opw == 2){ e1:(iv & 255); e1:((iv >> 8) & 255); return 0; };
    e4:iv;
    return 0;
}

// test mem,imm：F7 /0 id（byte: F6 /0 ib）
open ls_bit64 enc_test_mi:(ls_bit64)iv{
    ls_bit64 opw = cur_w:;
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    enc_pref:opw, r:0, x:xbit, b:bbit, force:0;
    ls_bit64 e1b = 0; or (opw == 1){ e1b = 246; }; or (opw != 1){ e1b = 247; }; e1:e1b;
    enc_mem:0;
    or (opw == 1){ e1:(iv & 255); return 0; };
    or (opw == 2){ e1:(iv & 255); e1:((iv >> 8) & 255); return 0; };
    e4:iv;
    return 0;
}

// 移位 mem,imm / mem,1 / mem,cl  —— 与 reg 版同一套 opcode，但 rm 是 mem
open ls_bit64 enc_shift_mi:(ls_bit64)digit, imm:(ls_bit64)iv{
    or (iv == 1){ enc_shift_m1:digit; return 0; };
    ls_bit64 opw = cur_w:;
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    enc_pref:opw, r:0, x:xbit, b:bbit, force:0;
    ls_bit64 e1b = 0; or (opw == 1){ e1b = 192; }; or (opw != 1){ e1b = 193; }; e1:e1b;
    enc_mem:digit;
    e1:(iv & 255);
    return 0;
}
open ls_bit64 enc_shift_m1:(ls_bit64)digit{
    ls_bit64 opw = cur_w:;
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    enc_pref:opw, r:0, x:xbit, b:bbit, force:0;
    ls_bit64 e1b = 0; or (opw == 1){ e1b = 208; }; or (opw != 1){ e1b = 209; }; e1:e1b;
    enc_mem:digit;
    return 0;
}
open ls_bit64 enc_shift_mcl:(ls_bit64)digit{
    ls_bit64 opw = cur_w:;
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    enc_pref:opw, r:0, x:xbit, b:bbit, force:0;
    ls_bit64 e1b = 0; or (opw == 1){ e1b = 210; }; or (opw != 1){ e1b = 211; }; e1:e1b;
    enc_mem:digit;
    return 0;
}

// group3 mem：idiv/div/neg/not/mul/imul(1操作) —— F7 /digit（byte: F6）
open ls_bit64 enc_grp3_m:(ls_bit64)digit{
    ls_bit64 opw = cur_w:;
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    enc_pref:opw, r:0, x:xbit, b:bbit, force:0;
    ls_bit64 e1b = 0; or (opw == 1){ e1b = 246; }; or (opw != 1){ e1b = 247; }; e1:e1b;
    enc_mem:digit;
    return 0;
}

// group5 mem：inc/dec —— FF /0 与 /1（byte: FE）
open ls_bit64 enc_grp5_m:(ls_bit64)digit{
    ls_bit64 opw = cur_w:;
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    enc_pref:opw, r:0, x:xbit, b:bbit, force:0;
    ls_bit64 e1b = 0; or (opw == 1){ e1b = 254; }; or (opw != 1){ e1b = 255; }; e1:e1b;
    enc_mem:digit;
    return 0;
}

// imul reg,mem：0F AF /r（reg=reg字段=b，rm=mem）
//   AT&T: imulq -8(%rbp), %rax → 48 0F AF 45 F8
open ls_bit64 enc_imul_rm:(){
    ls_bit64 opw = cur_w:;
    ls_bit64 rbit = 0;
    or (b_reg >= 8){ rbit = 1; };
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    enc_pref:opw, r:rbit, x:xbit, b:bbit, force:0;
    e1:15; e1:175;     // 0F AF
    enc_mem:b_reg;
    return 0;
}

// imul reg, mem, imm：69 /r id（imm8 可容 → 6B /r ib）
//   AT&T: imulq $5, -8(%rbp), %rax → 48 6B 45 F8 05
open ls_bit64 enc_imul_rmi:(ls_bit64)dst, imm:(ls_bit64)iv{
    ls_bit64 opw = cur_w:;
    ls_bit64 rbit = 0;
    or (dst >= 8){ rbit = 1; };
    // m_base/m_index 可能来自 a 槽或 b 槽：按 b_kind 取；b_kind==MEM 时 m_* 已是 b 槽
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    ls_bit64 is8 = 0;
    ls_bit64 sh = iv + 128;
    or (sh <= 255){ is8 = 1; };
    enc_pref:opw, r:rbit, x:xbit, b:bbit, force:0;
    or (is8 == 1){ e1:107; enc_mem:dst; e1:(iv & 255); return 0; };
    e1:105; enc_mem:dst; e4:iv;
    return 0;
}

// imul reg, imm 简写（imulq $5, %rax → 48 6B C0 05）：dst=rm=b_reg，reg 字段=b_reg
//   REX 只要 W（reg 字段和 rm 同一寄存器，编号>=8 时 REX.R/REX.B 均需置位）
open ls_bit64 enc_imul_ri:(ls_bit64)iv{
    ls_bit64 opw = cur_w:;
    ls_bit64 rbit = 0;
    ls_bit64 bbit = 0;
    or (b_reg >= 8){ rbit = 1; bbit = 1; };
    ls_bit64 is8 = 0;
    ls_bit64 sh = iv + 128;
    or (sh <= 255){ is8 = 1; };
    enc_pref:opw, r:rbit, x:0, b:bbit, force:0;
    or (is8 == 1){ e1:107; enc_modrm:3, reg:b_reg, rm:b_reg; e1:(iv & 255); return 0; };
    e1:105; enc_modrm:3, reg:b_reg, rm:b_reg; e4:iv;
    return 0;
}

// 0F B6/B7/BE/BF（movzx/movsx）mem→reg：a=mem，b=dst(reg)
open ls_bit64 enc_movzx_m:(ls_bit64)opc,(ls_bit64)w{
    // 注：w = dst 宽度（2/4/8）
    ls_bit64 rbit = 0;
    or (b_reg >= 8){ rbit = 1; };
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    ls_bit64 wbit = 0;
    or (w == 8){ wbit = 1; };
    or (wbit == 1 || rbit == 1 || xbit == 1 || bbit == 1){
        ls_bit64 rv = 64 + (wbit << 3) + (rbit << 2) + (xbit << 1) + bbit;
        e1:rv;
    };
    e1:15;
    e1:opc;
    enc_mem:b_reg;
    return 0;
}

// movsxd（movslq）mem→reg：48 63 /r
open ls_bit64 enc_movsxd_m:(){
    ls_bit64 rbit = 0;
    or (b_reg >= 8){ rbit = 1; };
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    e1:(72 + (rbit << 2) + bbit + (xbit * 2));   // 48 | R | X | B
    e1:99;                                        // 63
    enc_mem:b_reg;
    return 0;
}

// lea mem→reg：8D /r（无 REX.W 也可；按 dst 宽度/64 位默认 REX.W 由 cur_w 决定）
//   AT&T: lea -8(%rbp), %rax → 48 8D 45 F8
open ls_bit64 enc_lea_m:(){
    ls_bit64 opw = cur_w:;
    ls_bit64 rbit = 0;
    or (b_reg >= 8){ rbit = 1; };
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    ls_bit64 w = 0;
    or (opw == 8){ w = 1; };
    or (w == 1 || rbit == 1 || xbit == 1 || bbit == 1){
        ls_bit64 rv = 64 + (w << 3) + (rbit << 2) + (xbit << 1) + bbit;
        e1:rv;
    };
    e1:141;     // 8D
    enc_mem:b_reg;
    return 0;
}

// setcc mem：0F 9x /0（rm=mem，byte 语义）
open ls_bit64 enc_setcc_m:(ls_bit64)cc{
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    enc_pref:1, r:0, x:xbit, b:bbit, force:0;
    e1:15;
    e1:(144 + (cc & 15));
    enc_mem:0;
    return 0;
}

// push/pop mem：FF /6 与 FF /0（rm=mem，无 REX.W）
open ls_bit64 enc_push_m:(){
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    or (xbit == 1 || bbit == 1){
        e1:(64 + (xbit << 1) + bbit);
    };
    e1:255;
    enc_mem:6;
    return 0;
}
open ls_bit64 enc_pop_m:(){
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    or (xbit == 1 || bbit == 1){
        e1:(64 + (xbit << 1) + bbit);
    };
    e1:143;     // 8F /0
    enc_mem:0;
    return 0;
}

// ============================================================
// ★ 2026-12-18 补充：mem 相关操作数辅助
//   判断当前 op 是否有 mem 操作数（在 a 或 b）
// ============================================================
open ls_bit64 has_mem_operand:(){
    ls_bit64 ak = a_kind_g:;
    ls_bit64 bk = b_kind_g:;
    or (ak == OK_MEM){ return 1; };
    or (bk == OK_MEM){ return 1; };
    return 0;
}

// sym 操作数的长度（as_decode 填 name 时同步记长度）
ls_bit64 a_symlen; ls_bit64 b_symlen;
open ls_bit64 seta_sym2:(ls_bit64)s, slen:(ls_bit64)slen{ a_kind = OK_SYM; a_sym = s; a_symlen = slen; return 0; }
open ls_bit64 setb_sym2:(ls_bit64)s, slen:(ls_bit64)slen{ b_kind = OK_SYM; b_sym = s; b_symlen = slen; return 0; }
open ls_bit64 a_sym_g:(){ return a_sym; }
open ls_bit64 b_sym_g:(){ return b_sym; }
open ls_bit64 a_symlen_g:(){ return a_symlen; }
open ls_bit64 b_symlen_g:(){ return b_symlen; }

open ls_bit64 a_scale_g:(){ return m_scale; }
open ls_bit64 m_scale_g:(){ return m_scale; }
open ls_bit64 m_base_g:(){ return m_base; }
open ls_bit64 m_index_g:(){ return m_index; }
open ls_bit64 b_w_g:(){ return b_w; }
open ls_bit64 g_ow_g:(){ return g_ow; }
open ls_bit64 a_reg_g:(){ return a_reg; }
open ls_bit64 b_reg_g:(){ return b_reg; }
open ls_bit64 a_cls_g:(){ return a_cls; }
open ls_bit64 b_cls_g:(){ return b_cls; }

// ★ 2026-12-21：movq GPR↔XMM（clang: 66 48 0F 6E /r  = movq gpr,xmm ; 66 48 0F 7E /r = movq xmm,gpr）
//   AT&T src=a dst=b；reg 字段永远是 xmm，rm 是 gpr
open ls_bit64 enc_movq_gx:(){
    // a=gpr, b=xmm → 66 REX.W 0F 6E /r  (modrm.reg=b_xmm, rm=a_gpr)
    ls_bit64 g = a_reg; ls_bit64 x = b_reg;
    e1:102;                                  // 0x66
    ls_bit64 rbit = 0; or (x >= 8){ rbit = 1; };
    ls_bit64 bbit = 0; or (g >= 8){ bbit = 1; };
    e1:(64 + 8 + (rbit << 2) + bbit);         // REX.W | R | B
    e1:15; e1:110;                            // 0F 6E
    enc_modrm:3, reg:x, rm:g;
    return 0;
}

// a=xmm, b=gpr → 66 0F 7E /r（movd xmm→r/m32 方向；无 REX.W）
open ls_bit64 enc_movd_xg:(){
    ls_bit64 x = a_reg; ls_bit64 g = b_reg;
    e1:102;                                  // 0x66
    ls_bit64 rbit = 0; or (x >= 8){ rbit = 1; };
    ls_bit64 bbit = 0; or (g >= 8){ bbit = 1; };
    or (rbit != 0 || bbit != 0){ e1:(64 + (rbit << 2) + bbit); };
    e1:15; e1:126;                            // 0F 7E
    enc_modrm:3, reg:x, rm:g;
    return 0;
}

// a=xmm, b=mem → 66 0F D6 /r（movq xmm → r/m64）
open ls_bit64 enc_movq_xm:(){
    ls_bit64 x = a_reg;
    e1:102;                                  // 0x66
    ls_bit64 rbit = 0; or (x >= 8){ rbit = 1; };
    ls_bit64 xbit = mem_rex_x:;
    ls_bit64 bbit = mem_rex_b:;
    or (rbit != 0 || xbit != 0 || bbit != 0){
        e1:(64 + (rbit << 2) + (xbit << 1) + bbit);
    };
    e1:15; e1:214;                            // 0F D6
    enc_mem:x;
    return 0;
}
open ls_bit64 enc_movq_xg:(){
    // a=xmm, b=gpr → 66 REX.W 0F 7E /r  (modrm.reg=a_xmm, rm=b_gpr)
    ls_bit64 x = a_reg; ls_bit64 g = b_reg;
    e1:102;                                  // 0x66
    ls_bit64 rbit = 0; or (x >= 8){ rbit = 1; };
    ls_bit64 bbit = 0; or (g >= 8){ bbit = 1; };
    e1:(64 + 8 + (rbit << 2) + bbit);
    e1:15; e1:126;                            // 0F 7E
    enc_modrm:3, reg:x, rm:g;
    return 0;
}
