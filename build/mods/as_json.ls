module as_json;
import ls_platform;

// ============================================================
// LSA 汇编器 —— 极简 JSON 读取器（读 libls_platform.json）
//
// 契约见 docs/汇编器开发文档.md §4。只针对该契约结构，不做通用 JSON。
// 游标 + 递归下降。连山无 of 链（实测 of(...) 报 no code between or blocks），
// 一律用独立的 or (){}; 块。
// ============================================================

extern ls_bit64 ls_alloc:(ls_bit64)n;

ls_bit64 g_jp;

open ls_bit64 js_skip_ws:(){
    loop (; ; ; ;) {
        ls_bit64 c = ls_plat_load1:g_jp;
        or (c == 0){ return 0; };   // ★ 2026-12-20：NUL 不再空转死循环（空文件/截断 JSON）
        or (c == 32){ g_jp = g_jp + 1; };
        or (c == 9){ g_jp = g_jp + 1; };
        or (c == 10){ g_jp = g_jp + 1; };
        or (c == 13){ g_jp = g_jp + 1; };
        or (c != 32 && c != 9 && c != 10 && c != 13){ return 0; };
    };
    return 0;
}

open ls_bit64 js_expect:(ls_bit64)c{
    js_skip_ws:;
    ls_bit64 x = ls_plat_load1:g_jp;
    or (x != c){ return 0 - 1; };
    g_jp = g_jp + 1;
    return 0;
}

// ★ 2026-12-20：js_* 的失败判定。ls_bit64 是无符号，`x < 0` 编译成 setb → 对 -1(0xFFFF..) 恒假。
//   统一用「x + 1 == 0」判负（成功路径的返回值都是 0 或正数）。
open ls_bit64 is_fail:(ls_bit64)v{ or (v + 1 == 0){ return 1; }; return 0; }

ls_bit64 g_str_ptr;
ls_bit64 g_str_len;

open ls_bit64 js_string:(){
    ls_bit64 rc = js_expect:34;
    ls_bit64 f0 = is_fail:rc;
    or (f0 == 1){ return rc; };
    ls_bit8 *buf = ls_alloc:4096;
    ls_bit64 bp = buf;
    ls_bit64 w = 0;
    loop (; ; ; ;) {
        ls_bit64 c = ls_plat_load1:g_jp;
        or (c == 0){ return 0 - 2; };
        or (c == 34){ g_jp = g_jp + 1; loopStop; };
        or (c == 92){
            g_jp = g_jp + 1;
            ls_bit64 e = ls_plat_load1:g_jp;
            ls_bit64 out = e;
            or (e == 110){ out = 10; };
            or (e == 114){ out = 13; };
            or (e == 116){ out = 9; };
            or (e == 34){ out = 34; };
            or (e == 92){ out = 92; };
            or (e == 47){ out = 47; };
            ls_plat_store1:(bp + w),v:out;
            w = w + 1;
            g_jp = g_jp + 1;
        };
        or (c != 92 && c != 0 && c != 34){
            ls_plat_store1:(bp + w),v:c;
            w = w + 1;
            g_jp = g_jp + 1;
        };
    };
    ls_plat_store1:(bp + w),v:0;
    g_str_ptr = bp;
    g_str_len = w;
    return 0;
}

ls_bit64 g_int_val;
open ls_bit64 js_int:(){
    js_skip_ws:;
    ls_bit64 neg = 0;
    ls_bit64 c = ls_plat_load1:g_jp;
    or (c == 45){ neg = 1; g_jp = g_jp + 1; };
    ls_bit64 v = 0;
    loop (; ; ; ;) {
        c = ls_plat_load1:g_jp;
        or (c < 48){ loopStop; };
        or (c > 57){ loopStop; };
        v = v * 10 + (c - 48);
        g_jp = g_jp + 1;
    };
    or (neg == 1){ v = 0 - v; };
    g_int_val = v;
    return 0;
}

open ls_bit64 js_skip_value:(){
    js_skip_ws:;
    ls_bit64 c = ls_plat_load1:g_jp;
    or (c == 34){ js_string:; return 0; };
    or (c == 123){
        g_jp = g_jp + 1;
        loop (; ; ; ;) {
            js_skip_ws:;
            ls_bit64 dv = ls_plat_load1:g_jp;
            or (dv == 0){ return 0 - 2; };   // ★ 2026-12-20：截断对象不再死循环
            or (dv == 125){ g_jp = g_jp + 1; loopStop; };
            or (dv == 44){ g_jp = g_jp + 1; };
            or (dv != 44 && dv != 125){
                js_string:;
                js_expect:58;
                js_skip_value:;
            };
        };
        return 0;
    };
    or (c == 91){
        g_jp = g_jp + 1;
        loop (; ; ; ;) {
            js_skip_ws:;
            ls_bit64 dw = ls_plat_load1:g_jp;
            or (dw == 0){ return 0 - 2; };   // ★ 2026-12-20：截断数组不再死循环
            or (dw == 93){ g_jp = g_jp + 1; loopStop; };
            or (dw == 44){ g_jp = g_jp + 1; };
            or (dw != 44 && dw != 93){ js_skip_value:; };
        };
        return 0;
    };
    loop (; ; ; ;) {
        c = ls_plat_load1:g_jp;
        or (c == 0){ loopStop; };
        or (c == 44){ loopStop; };
        or (c == 125){ loopStop; };
        or (c == 93){ loopStop; };
        or (c == 32){ loopStop; };
        or (c == 10){ loopStop; };
        or (c == 9){ loopStop; };
        or (c == 13){ loopStop; };
        g_jp = g_jp + 1;
    };
    return 0;
}

// ---- 跨模块 getter/setter（模块级变量对外不可见）----
open ls_bit64 js_get_jp:(){ return g_jp; }
open ls_bit64 js_set_jp:(ls_bit64)p{ g_jp = p; return 0; }
open ls_bit64 js_get_str_ptr:(){ return g_str_ptr; }
open ls_bit64 js_get_str_len:(){ return g_str_len; }
open ls_bit64 js_get_int:(){ return g_int_val; }

open ls_bit64 js_peek:(){
    return ls_plat_load1:g_jp;
}
