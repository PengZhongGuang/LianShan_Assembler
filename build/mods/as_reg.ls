module as_reg;
import ls_platform;

// ============================================================
// LSA 寄存器表 x86_64
//   给每个寄存器名一个编号 + 位宽 + 是否需 REX + 是否扩展(r8-r15)。
//   编码器据此算 REX 位、ModRM.reg/rm。
//
// 编号约定（沿用 x86 的 reg 字段编号 0..15）：
//   rax=0 rcx=1 rdx=2 rbx=3 rsp=4 rbp=5 rsi=6 rdi=7 r8..r15=8..15
//   xmm0..xmm15 = 编号 0..15（另存类别）
// ============================================================

// 寄存器类别
open const ls_bit64 RC_GPR = 0;
open const ls_bit64 RC_XMM = 1;
// 8 位寄存器「编码位」：0=al..bl(dl,cl)；1=spl/bpl/sil/dil（需 REX 0x40）；2=r8b..r15b（需 REX.B）
//   注：同编号的 al(0) 与 spl(4) 都 num=4? 不会——al=0 cl=1 dl=2 bl=3，
//   但 spl=4(编号4) bpl=5 sil=6 dil=7 r8b=8.. → 与 64 位编号一致。
ls_bit64 g_reg_rex8;

// 位宽（字节）
open const ls_bit64 RW_8  = 1;
open const ls_bit64 RW_16 = 2;
open const ls_bit64 RW_32 = 4;
open const ls_bit64 RW_64 = 8;

// 全局输出：reg_num / reg_w / reg_cls / reg_rex（需要 REX 吗：spl/bpl/sil/dil 需）
ls_bit64 g_reg_num;
ls_bit64 g_reg_w;
ls_bit64 g_reg_cls;
ls_bit64 g_reg_rex;
ls_bit64 g_reg_ok;

extern ls_bit64 ls_char_at:(ls_bit64)s,i:(ls_bit64)i;
extern ls_bit64 ls_strcmp:(ls_bit64)a,b:(ls_bit64)b;

// 取一个寄存器名的首字符转小写（连山 strcmp 区分大小写，这里统一比较）
open ls_bit64 reg_lc:(ls_bit64)c{
    or (c >= 65 && c <= 90){ return c + 32; };
    return c;
}

// 字符串相等（忽略大小写）—— 因为源码可能写 RAX/rax/RAX
open ls_bit64 reg_eqi:(ls_bit8 *)pp,lit:(ls_bit8 *)qq{
    ls_bit64 p = pp;
    ls_bit64 q = qq;

    ls_bit64 i = 0;
    loop (; ; ; ;) {
        ls_bit64 a = ls_plat_load1:(p + i);
        ls_bit64 b = ls_plat_load1:(q + i);
        or (a == 0 && b == 0){ return 1; };
        ls_bit64 la = reg_lc:a;
        ls_bit64 lb = reg_lc:b;
        or (la != lb){ return 0; };
        i = i + 1;
    };
    return 0;
}

// ls_bit64 地址 vs 字面量（供 reg_lookup_core 用）
open ls_bit64 reg_eqli:(ls_bit64)p,lit:(ls_bit8 *)qq{
    ls_bit64 q = qq;
    ls_bit64 i = 0;
    loop (; ; ; ;) {
        ls_bit64 a = ls_plat_load1:(p + i);
        ls_bit64 b = ls_plat_load1:(q + i);
        or (a == 0 && b == 0){ return 1; };
        ls_bit64 la = reg_lc:a;
        ls_bit64 lb = reg_lc:b;
        or (la != lb){ return 0; };
        i = i + 1;
    };
    return 0;
}

// 解析寄存器：命中返回 1 并填全局；未命中返回 0
open ls_bit64 reg_lookup_core:(ls_bit64)name{
    g_reg_ok = 0;
    g_reg_rex8 = 0;

    // ---- 64 位 GPR ----
    or (reg_eqli:name,lit:"rax"){ g_reg_num=0; g_reg_w=8; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"rcx"){ g_reg_num=1; g_reg_w=8; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"rdx"){ g_reg_num=2; g_reg_w=8; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"rbx"){ g_reg_num=3; g_reg_w=8; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"rsp"){ g_reg_num=4; g_reg_w=8; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"rbp"){ g_reg_num=5; g_reg_w=8; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"rsi"){ g_reg_num=6; g_reg_w=8; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"rdi"){ g_reg_num=7; g_reg_w=8; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"rip"){ g_reg_num=5; g_reg_w=8; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };  // RIP 特判，编码器另处理

    or (reg_eqli:name,lit:"r8"){  g_reg_num=8;  g_reg_w=8; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r9"){  g_reg_num=9;  g_reg_w=8; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r10"){ g_reg_num=10; g_reg_w=8; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r11"){ g_reg_num=11; g_reg_w=8; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r12"){ g_reg_num=12; g_reg_w=8; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r13"){ g_reg_num=13; g_reg_w=8; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r14"){ g_reg_num=14; g_reg_w=8; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r15"){ g_reg_num=15; g_reg_w=8; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };

    // ---- 32 位 ----
    or (reg_eqli:name,lit:"eax"){ g_reg_num=0; g_reg_w=4; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"ecx"){ g_reg_num=1; g_reg_w=4; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"edx"){ g_reg_num=2; g_reg_w=4; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"ebx"){ g_reg_num=3; g_reg_w=4; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"esp"){ g_reg_num=4; g_reg_w=4; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"ebp"){ g_reg_num=5; g_reg_w=4; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"esi"){ g_reg_num=6; g_reg_w=4; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"edi"){ g_reg_num=7; g_reg_w=4; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r8d"){  g_reg_num=8;  g_reg_w=4; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r9d"){  g_reg_num=9;  g_reg_w=4; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r10d"){ g_reg_num=10; g_reg_w=4; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r11d"){ g_reg_num=11; g_reg_w=4; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r12d"){ g_reg_num=12; g_reg_w=4; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r13d"){ g_reg_num=13; g_reg_w=4; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r14d"){ g_reg_num=14; g_reg_w=4; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r15d"){ g_reg_num=15; g_reg_w=4; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };

    // ---- 16 位 ----
    or (reg_eqli:name,lit:"ax"){ g_reg_num=0; g_reg_w=2; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"cx"){ g_reg_num=1; g_reg_w=2; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"dx"){ g_reg_num=2; g_reg_w=2; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"bx"){ g_reg_num=3; g_reg_w=2; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"sp"){ g_reg_num=4; g_reg_w=2; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"bp"){ g_reg_num=5; g_reg_w=2; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"si"){ g_reg_num=6; g_reg_w=2; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"di"){ g_reg_num=7; g_reg_w=2; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r8w"){  g_reg_num=8;  g_reg_w=2; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r9w"){  g_reg_num=9;  g_reg_w=2; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r10w"){ g_reg_num=10; g_reg_w=2; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r11w"){ g_reg_num=11; g_reg_w=2; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r12w"){ g_reg_num=12; g_reg_w=2; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r13w"){ g_reg_num=13; g_reg_w=2; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r14w"){ g_reg_num=14; g_reg_w=2; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r15w"){ g_reg_num=15; g_reg_w=2; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };

    // ---- 8 位 ----
    or (reg_eqli:name,lit:"al"){ g_reg_num=0; g_reg_w=1; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_rex8=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"cl"){ g_reg_rex8=0; g_reg_num=1; g_reg_w=1; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"dl"){ g_reg_rex8=0; g_reg_num=2; g_reg_w=1; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"bl"){ g_reg_rex8=0; g_reg_num=3; g_reg_w=1; g_reg_cls=RC_GPR; g_reg_rex=0; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"spl"){ g_reg_rex8=1; g_reg_num=4; g_reg_w=1; g_reg_cls=RC_GPR; g_reg_rex=1; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"bpl"){ g_reg_rex8=1; g_reg_num=5; g_reg_w=1; g_reg_cls=RC_GPR; g_reg_rex=1; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"sil"){ g_reg_rex8=1; g_reg_num=6; g_reg_w=1; g_reg_cls=RC_GPR; g_reg_rex=1; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"dil"){ g_reg_rex8=1; g_reg_num=7; g_reg_w=1; g_reg_cls=RC_GPR; g_reg_rex=1; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r8b"){  g_reg_rex8=2; g_reg_num=8;  g_reg_w=1; g_reg_cls=RC_GPR; g_reg_rex=1; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r9b"){  g_reg_rex8=2; g_reg_num=9;  g_reg_w=1; g_reg_cls=RC_GPR; g_reg_rex=1; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r10b"){ g_reg_rex8=2; g_reg_num=10; g_reg_w=1; g_reg_cls=RC_GPR; g_reg_rex=1; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r11b"){ g_reg_rex8=2; g_reg_num=11; g_reg_w=1; g_reg_cls=RC_GPR; g_reg_rex=1; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r12b"){ g_reg_rex8=2; g_reg_num=12; g_reg_w=1; g_reg_cls=RC_GPR; g_reg_rex=1; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r13b"){ g_reg_rex8=2; g_reg_num=13; g_reg_w=1; g_reg_cls=RC_GPR; g_reg_rex=1; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r14b"){ g_reg_rex8=2; g_reg_num=14; g_reg_w=1; g_reg_cls=RC_GPR; g_reg_rex=1; g_reg_ok=1; return 1; };
    or (reg_eqli:name,lit:"r15b"){ g_reg_rex8=2; g_reg_num=15; g_reg_w=1; g_reg_cls=RC_GPR; g_reg_rex=1; g_reg_ok=1; return 1; };

    // ---- xmm0..xmm15 ----
    or (xmm_num:name){ g_reg_w=16; g_reg_cls=RC_XMM; g_reg_rex=0; g_reg_ok=1; return 1; };

    return 0;
}

// 识别 xmmN（N=0..15），命中把编号写进 g_reg_num 返回 1
open ls_bit64 xmm_num:(ls_bit64)name{
    ls_bit64 np = name;
    // 前缀 "xmm"
    ls_bit64 c0 = ls_plat_load1:np;
    ls_bit64 lc0 = reg_lc:c0;
    or (lc0 != 120){ return 0; };        // x
    ls_bit64 c1 = ls_plat_load1:(np+1);
    ls_bit64 lc1 = reg_lc:c1;
    or (lc1 != 109){ return 0; };    // m
    ls_bit64 c2 = ls_plat_load1:(np+2);
    ls_bit64 lc2 = reg_lc:c2;
    or (lc2 != 109){ return 0; };    // m
    ls_bit64 d1 = ls_plat_load1:(np+3);
    or (d1 < 48){ return 0; };
    or (d1 > 57){ return 0; };
    ls_bit64 d2 = ls_plat_load1:(np+4);
    or (d2 == 0){
        g_reg_num = d1 - 48;
        return 1;
    };
    or (d2 < 48){ return 0; };
    or (d2 > 57){ return 0; };
    ls_bit64 e0 = ls_plat_load1:(np+5);
    or (e0 != 0){ return 0; };
    g_reg_num = (d1 - 48) * 10 + (d2 - 48);
    or (g_reg_num >= 16){ return 0; };
    return 1;
}

// ---- getter：跨模块读最近一次 reg_lookup 的结果（模块级变量对外不可见，用函数导出）----
open ls_bit64 reg_last_num:(){ return g_reg_num; }
open ls_bit64 reg_last_w:(){ return g_reg_w; }
open ls_bit64 reg_last_cls:(){ return g_reg_cls; }
open ls_bit64 reg_last_ok:(){ return g_reg_ok; }
open ls_bit64 reg_last_rex8:(){ return g_reg_rex8; }


// 公开入口：字面量用（ls_bit8*），变量用（ls_bit64）
open ls_bit64 reg_lookup:(ls_bit8 *)name{
    ls_bit64 a = name;
    return reg_lookup_core:a;
}
open ls_bit64 reg_lookup64:(ls_bit64)name{
    return reg_lookup_core:name;
}
