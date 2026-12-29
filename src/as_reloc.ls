module as_reloc;
import ls_platform;

// ============================================================
// 段 + 重定位 + 符号表模型（Mach-O 写出前的中间态）
//
// 段：text / cstring / const（data）
//   每个段：字节缓冲 ptr + 长度 + 重定位列表
// 重定位：{ offset(段内), sym_name, sym_len, type, len }
//   type 用 Mach-O x86_64 relocation type：
//     0=UNSIGNED 1=SIGNED 2=BRANCH 5=SUBTRACTOR
//   len: 0=1byte 1=2byte 2=4byte 3=8byte（2 的幂指数）
//
// 符号表：{ name, len, sect(段), offset, defined }
// ============================================================

extern ls_bit64 ls_alloc:(ls_bit64)n;

// 段编号（对应 Mach-O 段顺序）
// ★ 2026-12-17（S5）：补 __data/__bss/__proof —— LSL 契约要 5 节
open const ls_bit64 SECT_TEXT = 0;
open const ls_bit64 SECT_CSTR = 1;
open const ls_bit64 SECT_CONST = 2;
open const ls_bit64 SECT_DATA = 3;
open const ls_bit64 SECT_BSS = 4;
open const ls_bit64 SECT_PROOF = 5;
// ★ 2026-12-20：__lsfinger（函数体指纹段，对齐编译器 / 链接器 LSL）
open const ls_bit64 SECT_FINGER = 6;
// ★ 2026-12-21：__lsgdata（编译器 codegen 产出的模块级全局数据段；此前 LSA 不认 → 整节被丢）
open const ls_bit64 SECT_GDATA = 7;
// ★ 2026-12-21：__ls_ctor（编译器 codegen 的模块构造器表；此前 LSA 不认 → 跳过整段）
open const ls_bit64 SECT_CTOR = 8;
open const ls_bit64 SECT_COUNT = 9;

// ---- 段缓冲（每段：buf ptr / len / cap）----
//   BSS 不占文件：只记大小（sec_len），写 .o 时 offset=0
ls_bit64 sec_buf[9];
ls_bit64 sec_len[9];
ls_bit64 sec_cap[9];

open ls_bit64 sec_reset:(){
    ls_bit64 i = 0;
    loop (; i < SECT_COUNT ; ; ;) {
        ls_bit64 cap = 65536;
        ls_bit64 b = ls_alloc:cap;
        sec_buf[i] = b;
        sec_len[i] = 0;
        sec_cap[i] = cap;
        i = i + 1;
    };
    return 0;
}

open ls_bit64 sec_buf_g:(ls_bit64)s{ return sec_buf[s]; }
open ls_bit64 sec_len_g:(ls_bit64)s{ return sec_len[s]; }
open ls_bit64 sec_cap_g:(ls_bit64)s{ return sec_cap[s]; }
open ls_bit64 sec_cap_set:(ls_bit64)s,(ls_bit64)v{ sec_cap[s] = v; return 0; }
open ls_bit64 sec_buf_set:(ls_bit64)s,(ls_bit64)v{ sec_buf[s] = v; return 0; }

// ★ 2026-12-19（P4）：段缓冲扩容 —— cap 用完就翻倍 + 拷旧数据
//   原来 cap 写死 65536 且 sec_byte 不检查 → 写超就踩邻块（实测 71953B 也"成功"）
//   返回 1=扩了, 0=已够不用扩
open ls_bit64 sec_grow:(ls_bit64)s, need:(ls_bit64)need{
    ls_bit64 oldcap = sec_cap[s];
    or (need <= oldcap){ return 0; };
    ls_bit64 newcap = oldcap;
    loop (; newcap < need ; ; ;) {
        newcap = newcap * 2;
    };
    ls_bit64 oldbuf = sec_buf[s];
    ls_bit64 nb = ls_alloc:newcap;
    ls_bit64 i = 0;
    loop (; i < sec_len[s] ; ; ;) {
        ls_bit64 bv = ls_plat_load1:(oldbuf + i);
        ls_plat_store1:(nb + i), v:bv;
        i = i + 1;
    };
    sec_buf[s] = nb;
    sec_cap[s] = newcap;
    return 1;
}

// 往段 s 追加一字节
open ls_bit64 sec_byte:(ls_bit64)s, v:(ls_bit64)v{
    ls_bit64 n = sec_len[s];
    or (n + 1 > sec_cap[s]){ sec_grow:s, need:(n + 1); };
    ls_bit64 p = sec_buf[s] + n;
    ls_plat_store1:p, v:v;
    sec_len[s] = n + 1;
    return 0;
}

// 往段 s 追加 n 字节（小端，取 v 的低 n*8 位）
open ls_bit64 sec_uint:(ls_bit64)s, v:(ls_bit64)v, nb:(ls_bit64)nb{
    ls_bit64 i = 0;
    loop (; i < nb ; ; ;) {
        ls_bit64 shift = i * 8;
        sec_byte:s, v:((v >> shift) & 255);
        i = i + 1;
    };
    return 0;
}

// 往段 s 追加原始字节（从 src 拷 n 字节）
open ls_bit64 sec_raw:(ls_bit64)s, src:(ls_bit64)src, n:(ls_bit64)n{
    ls_bit64 i = 0;
    loop (; i < n ; ; ;) {
        ls_bit64 c = ls_plat_load1:(src + i);
        sec_byte:s, v:c;
        i = i + 1;
    };
    return 0;
}

// 往段 s 追加 0 字节 n 个
open ls_bit64 sec_zero:(ls_bit64)s, n:(ls_bit64)n{
    ls_bit64 i = 0;
    loop (; i < n ; ; ;) {
        sec_byte:s, v:0;
        i = i + 1;
    };
    return 0;
}

// ============================================================
// 重定位表（全局单表，每条记录所属段）
//   rel_sect[k] / rel_off[k] / rel_sym[k] / rel_symlen[k] / rel_type[k] / rel_len[k]
// ============================================================
ls_bit64 rel_n;
ls_bit64 rel_sect;   // base ptr 数组？用并行数组
ls_bit64 rel_off;
ls_bit64 rel_sym;
ls_bit64 rel_symlen;
ls_bit64 rel_type;
ls_bit64 rel_lenv;
ls_bit64 rel_cap;
open const ls_bit64 REL_CAP = 4096;

open ls_bit64 reloc_reset:(){
    rel_sect   = ls_alloc:(REL_CAP * 8);
    rel_off    = ls_alloc:(REL_CAP * 8);
    rel_sym    = ls_alloc:(REL_CAP * 8);
    rel_symlen = ls_alloc:(REL_CAP * 8);
    rel_type   = ls_alloc:(REL_CAP * 8);
    rel_lenv   = ls_alloc:(REL_CAP * 8);
    rel_cap = REL_CAP;
    rel_n = 0;
    return 0;
}

// ★ 2026-12-20：扩容拷贝辅助 —— 把 old 的 n 个 qword 拷到 new，返回新 buf
open ls_bit64 tbl_copy:(ls_bit64)dst,(ls_bit64)src,(ls_bit64)n{
    ls_bit64 j = 0;
    loop (; j < n ; ; ;) {
        ls_bit64 qv = ls_plat_load64:(src + j * 8);
        ls_plat_store64:(dst + j * 8), v:qv;
        j = j + 1;
    };
    return dst;
}

// ★ 2026-12-20：重定位表扩容（原来固定 REL_CAP=4096 且 reloc_add 不检查 → 写超踩内存）
// ★ 2026-12-24：改成「先 6 次 alloc → 统一 tbl_copy → 最后 swap」——
//   旧版是「分一个、拷一个、顺手改全局指针」，中途 ls_alloc 归零/重分配时可能
//   让 tbl_copy 读到已被动过的旧表；先全部分配再拷贝，最后一次性换指针更稳。
open ls_bit64 reloc_cap_g:(){ return rel_cap; }
open ls_bit64 rel_grow:(ls_bit64)need{
    ls_bit64 oldcap = rel_cap;
    or (need <= oldcap){ return 0; };
    ls_bit64 newcap = oldcap;
    loop (; newcap < need ; ; ;) {
        newcap = newcap * 2;
    };
    ls_bit64 oc = rel_n;
    ls_bit64 osect = rel_sect;
    ls_bit64 ooff  = rel_off;
    ls_bit64 osym  = rel_sym;
    ls_bit64 oslen = rel_symlen;
    ls_bit64 otype = rel_type;
    ls_bit64 olenv = rel_lenv;
    ls_bit64 nsect = ls_alloc:(newcap * 8);
    ls_bit64 noff  = ls_alloc:(newcap * 8);
    ls_bit64 nsym  = ls_alloc:(newcap * 8);
    ls_bit64 nslen = ls_alloc:(newcap * 8);
    ls_bit64 ntype = ls_alloc:(newcap * 8);
    ls_bit64 nlenv = ls_alloc:(newcap * 8);
    tbl_copy:nsect, src:osect, n:oc;
    tbl_copy:noff,  src:ooff,  n:oc;
    tbl_copy:nsym,  src:osym,  n:oc;
    tbl_copy:nslen, src:oslen, n:oc;
    tbl_copy:ntype, src:otype, n:oc;
    tbl_copy:nlenv, src:olenv, n:oc;
    rel_sect = nsect;
    rel_off  = noff;
    rel_sym  = nsym;
    rel_symlen = nslen;
    rel_type = ntype;
    rel_lenv = nlenv;
    rel_cap = newcap;
    return 1;
}

open ls_bit64 reloc_add:(ls_bit64)s, off:(ls_bit64)off, sym:(ls_bit64)sym, symlen:(ls_bit64)symlen, ty:(ls_bit64)ty, len:(ls_bit64)len{
    ls_bit64 k = rel_n;
    or (k + 1 > rel_cap){ rel_grow:(k + 1); };
    ls_plat_store64:(rel_sect + k * 8), v:s;
    ls_plat_store64:(rel_off + k * 8), v:off;
    ls_plat_store64:(rel_sym + k * 8), v:sym;
    ls_plat_store64:(rel_symlen + k * 8), v:symlen;
    ls_plat_store64:(rel_type + k * 8), v:ty;
    ls_plat_store64:(rel_lenv + k * 8), v:len;
    rel_n = k + 1;
    return 0;
}

open ls_bit64 reloc_n_g:(){ return rel_n; }
open ls_bit64 reloc_sect_g:(ls_bit64)k{ return ls_plat_load64:(rel_sect + k * 8); }
open ls_bit64 reloc_off_g:(ls_bit64)k{ return ls_plat_load64:(rel_off + k * 8); }
open ls_bit64 reloc_sym_g:(ls_bit64)k{ return ls_plat_load64:(rel_sym + k * 8); }
open ls_bit64 reloc_symlen_g:(ls_bit64)k{ return ls_plat_load64:(rel_symlen + k * 8); }
open ls_bit64 reloc_type_g:(ls_bit64)k{ return ls_plat_load64:(rel_type + k * 8); }
open ls_bit64 reloc_len_g:(ls_bit64)k{ return ls_plat_load64:(rel_lenv + k * 8); }

// ============================================================
// 符号表（定义 + 引用）
//   sym_name / sym_len / sym_sect / sym_off / sym_defined / sym_globl
// ============================================================
ls_bit64 sym_n;
ls_bit64 sym_name;
ls_bit64 sym_slen;
ls_bit64 sym_sect;
ls_bit64 sym_off;
ls_bit64 sym_defined;
ls_bit64 sym_globl;
ls_bit64 sym_cap;
open const ls_bit64 SYM_CAP = 4096;

open ls_bit64 sym_reset:(){
    sym_name    = ls_alloc:(SYM_CAP * 8);
    sym_slen    = ls_alloc:(SYM_CAP * 8);
    sym_sect    = ls_alloc:(SYM_CAP * 8);
    sym_off     = ls_alloc:(SYM_CAP * 8);
    sym_defined = ls_alloc:(SYM_CAP * 8);
    sym_globl   = ls_alloc:(SYM_CAP * 8);
    sym_cap = SYM_CAP;
    sym_n = 0;
    sym_ht = 0;
    sym_ht_sz = 0;
    sym_ht_mask = 0;
    return 0;
}

// ★ 2026-12-20：符号表扩容（原来固定 SYM_CAP=4096 且 sym_add 不检查 → 写超踩内存）
open ls_bit64 sym_grow:(ls_bit64)need{
    // ★ 2026-12-22：崩溃根因 —— ls_alloc 清零！
    //   第 1 次扩容的 ls_alloc 把旧表（sym_name[0..0xfff]）清零了，后面的 tbl_copy 只能
    //   拷到已经被清零的「旧表」，sym_name[0..0xfff] 全变 0 → sym_find 读 sym_name[k]
    //   得 0 → str_eqq 读 (0+k) → ls_plat_load1 读垃圾地址 → SIGSEGV。
    //   修法：先整张表拷进「新表」，**最后** 才把符号表指针 swap（tbl_copy 用旧指针读、
    //   新指针写，ls_alloc 放它清零→旧数据还在；只有全部拷完才覆盖全局指针）。
    ls_bit64 oldcap = sym_cap;
    or (need <= oldcap){ return 0; };
    ls_bit64 newcap = oldcap;
    loop (; newcap < need ; ; ;) {
        newcap = newcap * 2;
    };
    ls_bit64 oc = sym_n;
    ls_bit64 oname = sym_name;
    ls_bit64 oslen = sym_slen;
    ls_bit64 osect = sym_sect;
    ls_bit64 ooff = sym_off;
    ls_bit64 odef = sym_defined;
    ls_bit64 oglb = sym_globl;
    // ★ 2026-12-22（第二处）：6 个表必须「先全部分配完，再全部分享拷贝」。
    //   之前是「分一个、拷一个」→ 第 2 次 ls_alloc 可能把第 1 个新表所在的
    //   同一 chunk 又切一段给别处（arena 层切换/扩展），进而 tbl_copy 读到
    //   未初始化（垃圾）表项。改成：先 6 次 alloc 拿到 6 个指针，再统一拷贝，
    //   最后统一写回符号表全局指针（只在最后 swap）。
    ls_bit64 nname = ls_alloc:(newcap * 8);
    ls_bit64 nslen = ls_alloc:(newcap * 8);
    ls_bit64 nsect = ls_alloc:(newcap * 8);
    ls_bit64 noff  = ls_alloc:(newcap * 8);
    ls_bit64 ndef  = ls_alloc:(newcap * 8);
    ls_bit64 nglb  = ls_alloc:(newcap * 8);
    tbl_copy:nname, src:oname, n:oc;
    tbl_copy:nslen, src:oslen, n:oc;
    tbl_copy:nsect, src:osect, n:oc;
    tbl_copy:noff,  src:ooff,  n:oc;
    tbl_copy:ndef,  src:odef,  n:oc;
    tbl_copy:nglb,  src:oglb,  n:oc;
    sym_name = nname;
    sym_slen = nslen;
    sym_sect = nsect;
    sym_off  = noff;
    sym_defined = ndef;
    sym_globl = nglb;
    sym_cap = newcap;
    // ★ 2026-12-24：扩容后 hash 表大小恒定为 2^k >= 2*sym_cap —— 重建
    sym_ht_sz = 0;
    sym_ht_rebuild:;
    return 1;
}

// ============================================================
// ★ 2026-12-24：符号查找 hash 表（开放寻址，槽存 idx+1，0=空）
//   sym_find 原来是 O(n) 线性扫（50000 行时 ~11.7M 次 str_eqq → 秒级）
// ============================================================
ls_bit64 sym_ht;
ls_bit64 sym_ht_mask;
ls_bit64 sym_ht_sz;

open ls_bit64 sym_hash:(ls_bit64)p,(ls_bit64)n{
    // FNV-1a 64
    ls_bit64 h = 14695981039346656037;
    ls_bit64 i = 0;
    loop (; i < n ; ; ;) {
        ls_bit64 ch = ls_plat_load1:(p + i);
        h = h ^ ch;
        h = h * 1099511628211;
        i = i + 1;
    };
    return h;
}

open ls_bit64 sym_ht_rebuild:(){
    // 表大小 = 2^k >= 2*sym_cap
    ls_bit64 need = sym_cap * 2;
    ls_bit64 sz = 1024;
    loop (; sz < need ; ; ;) {
        sz = sz * 2;
    };
    sym_ht = ls_alloc:(sz * 8);
    sym_ht_sz = sz;
    sym_ht_mask = sz - 1;
    ls_bit64 k = 0;
    loop (; k < sym_n ; ; ;) {
        ls_bit64 nm = ls_plat_load64:(sym_name + k * 8);
        ls_bit64 nl = ls_plat_load64:(sym_slen + k * 8);
        ls_bit64 h = sym_hash:nm,n:nl;
        ls_bit64 slot = h & sym_ht_mask;
        loop (; ; ; ;) {
            ls_bit64 cur = ls_plat_load64:(sym_ht + slot * 8);
            or (cur == 0){
                ls_plat_store64:(sym_ht + slot * 8), v:(k + 1);
                loopStop;
            };
            slot = (slot + 1) & sym_ht_mask;
        };
        k = k + 1;
    };
    return 0;
}

// 字符串比较（p/plen 与 q/qlen 相等返回 1）
open ls_bit64 str_eqq:(ls_bit64)p, plen:(ls_bit64)plen, q:(ls_bit64)q, qlen:(ls_bit64)qlen{
    or (plen != qlen){ return 0; };
    ls_bit64 i = 0;
    loop (; i < plen ; ; ;) {
        ls_bit64 a = ls_plat_load1:(p + i);
        ls_bit64 b = ls_plat_load1:(q + i);
        or (a != b){ return 0; };
        i = i + 1;
    };
    return 1;
}

// 查找符号名，返回索引或 -1
open ls_bit64 sym_find:(ls_bit64)name, nlen:(ls_bit64)nlen{
    // ★ 2026-12-24：空名/超长名直接认为「没有这个符号」（原来进 sym_hash 读 name[0] → 崩）
    or (nlen == 0){ return 0 - 1; };
    or (nlen > 500){ return 0 - 1; };
    or (sym_ht_sz == 0){ sym_ht_rebuild:; };
    ls_bit64 h = sym_hash:name,n:nlen;
    ls_bit64 slot = h & sym_ht_mask;
    loop (; ; ; ;) {
        ls_bit64 cur = ls_plat_load64:(sym_ht + slot * 8);
        or (cur == 0){ return 0 - 1; };
        ls_bit64 k = cur - 1;
        ls_bit64 sn = ls_plat_load64:(sym_name + k * 8);
        ls_bit64 sl = ls_plat_load64:(sym_slen + k * 8);
        ls_bit64 eq = str_eqq:sn,plen:sl,q:name,qlen:nlen;
        or (eq == 1){ return k; };
        slot = (slot + 1) & sym_ht_mask;
    };
    return 0 - 1;
}

// 新增符号，返回索引
open ls_bit64 sym_add:(ls_bit64)name, nlen:(ls_bit64)nlen{
    ls_bit64 k = sym_n;
    or (k + 1 > sym_cap){ sym_grow:(k + 1); };
    ls_plat_store64:(sym_name + k * 8), v:name;
    ls_plat_store64:(sym_slen + k * 8), v:nlen;
    ls_plat_store64:(sym_sect + k * 8), v:0;
    ls_plat_store64:(sym_off + k * 8), v:0;
    ls_plat_store64:(sym_defined + k * 8), v:0;
    ls_plat_store64:(sym_globl + k * 8), v:0;
    sym_n = k + 1;
    // ★ 2026-12-24：插入 hash 表（槽存 idx+1）
    or (sym_ht_sz == 0){ sym_ht_rebuild:; };
    ls_bit64 h = sym_hash:name,n:nlen;
    ls_bit64 slot = h & sym_ht_mask;
    loop (; ; ; ;) {
        ls_bit64 cur = ls_plat_load64:(sym_ht + slot * 8);
        or (cur == 0){
            ls_plat_store64:(sym_ht + slot * 8), v:(k + 1);
            loopStop;
        };
        slot = (slot + 1) & sym_ht_mask;
    };
    return k;
}

// 确保符号存在，返回索引
open ls_bit64 sym_ensure:(ls_bit64)name, nlen:(ls_bit64)nlen{
    ls_bit64 idx = sym_find:name,nlen:nlen;
    or (idx + 1 != 0){ return idx; };
    return sym_add:name,nlen:nlen;
}

// 定义符号位置（段/偏移/是否导出）
open ls_bit64 sym_define:(ls_bit64)name, nlen:(ls_bit64)nlen, sect:(ls_bit64)sect, off:(ls_bit64)off, globl:(ls_bit64)globl{
    ls_bit64 idx = sym_ensure:name,nlen:nlen;
    ls_plat_store64:(sym_sect + idx * 8), v:sect;
    ls_plat_store64:(sym_off + idx * 8), v:off;
    ls_plat_store64:(sym_defined + idx * 8), v:1;
    or (globl == 1){ ls_plat_store64:(sym_globl + idx * 8), v:1; };
    return idx;
}

open ls_bit64 sym_n_g:(){ return sym_n; }
open ls_bit64 sym_name_g:(ls_bit64)k{ return ls_plat_load64:(sym_name + k * 8); }
open ls_bit64 sym_len_g:(ls_bit64)k{ return ls_plat_load64:(sym_slen + k * 8); }
open ls_bit64 sym_sect_g:(ls_bit64)k{ return ls_plat_load64:(sym_sect + k * 8); }
open ls_bit64 sym_off_g:(ls_bit64)k{ return ls_plat_load64:(sym_off + k * 8); }
open ls_bit64 sym_defined_g:(ls_bit64)k{ return ls_plat_load64:(sym_defined + k * 8); }
open ls_bit64 sym_globl_g:(ls_bit64)k{ return ls_plat_load64:(sym_globl + k * 8); }

// 段内偏移查询：给定符号名，若已定义返回 {sect, off}；未定义返回 -1
//   用两个输出：sect 存到 g_lbl_sect, off 存到 g_lbl_off, 返回 1/0
open ls_bit64 g_lbl_sect;
open ls_bit64 g_lbl_off;
open ls_bit64 sym_lookup_def:(ls_bit64)name, nlen:(ls_bit64)nlen{
    ls_bit64 idx = sym_find:name,nlen:nlen;
    or (idx + 1 == 0){ return 0; };
    ls_bit64 df = ls_plat_load64:(sym_defined + idx * 8);
    or (df != 1){ return 0; };
    g_lbl_sect = ls_plat_load64:(sym_sect + idx * 8);
    g_lbl_off  = ls_plat_load64:(sym_off + idx * 8);
    return 1;
}

// ============================================================
// 本地 fixup：段内 PC 相对的已知符号，编码时占位、最后回填
//   fix_seg[k] / fix_off[k]（占位字段在段内偏移）/
//   fix_sym[k] / fix_symlen[k] / fix_pcrel_end[k]（PC 相对基准 = 占位后位置）/
//   fix_len[k]（字段字节数 4/8）
//   回填值 = sym_off - fix_pcrel_end（PC 相对）；若非 PC 相对则 = sym_off
// ============================================================
ls_bit64 fix_n;
ls_bit64 fix_seg;
ls_bit64 fix_off;
ls_bit64 fix_sym;
ls_bit64 fix_symlen;
ls_bit64 fix_pcend;
ls_bit64 fix_lenf;
ls_bit64 fix_ty;      // ★ 2026-12-26：fixup 的 reloc 类型（1=SIGNED 2=BRANCH，默认 1）
ls_bit64 fix_cap;
open const ls_bit64 FIX_CAP = 8192;

open ls_bit64 fix_reset:(){
    fix_seg    = ls_alloc:(FIX_CAP * 8);
    fix_off    = ls_alloc:(FIX_CAP * 8);
    fix_sym    = ls_alloc:(FIX_CAP * 8);
    fix_symlen = ls_alloc:(FIX_CAP * 8);
    fix_pcend  = ls_alloc:(FIX_CAP * 8);
    fix_lenf   = ls_alloc:(FIX_CAP * 8);
    fix_ty     = ls_alloc:(FIX_CAP * 8);
    fix_cap = FIX_CAP;
    fix_n = 0;
    return 0;
}

// ★ 2026-12-20：fixup 表扩容（原来固定 FIX_CAP=8192 且 fix_add 不检查 → 写超踩内存）
open ls_bit64 fix_grow:(ls_bit64)need{
    ls_bit64 oldcap = fix_cap;
    or (need <= oldcap){ return 0; };
    ls_bit64 newcap = oldcap;
    loop (; newcap < need ; ; ;) {
        newcap = newcap * 2;
    };
    ls_bit64 oc = fix_n;
    ls_bit64 ob = fix_seg;
    fix_seg = ls_alloc:(newcap * 8);
    tbl_copy:fix_seg, src:ob, n:oc;
    ob = fix_off;
    fix_off = ls_alloc:(newcap * 8);
    tbl_copy:fix_off, src:ob, n:oc;
    ob = fix_sym;
    fix_sym = ls_alloc:(newcap * 8);
    tbl_copy:fix_sym, src:ob, n:oc;
    ob = fix_symlen;
    fix_symlen = ls_alloc:(newcap * 8);
    tbl_copy:fix_symlen, src:ob, n:oc;
    ob = fix_pcend;
    fix_pcend = ls_alloc:(newcap * 8);
    tbl_copy:fix_pcend, src:ob, n:oc;
    ob = fix_lenf;
    fix_lenf = ls_alloc:(newcap * 8);
    tbl_copy:fix_lenf, src:ob, n:oc;
    ob = fix_ty;
    fix_ty = ls_alloc:(newcap * 8);
    tbl_copy:fix_ty, src:ob, n:oc;
    fix_cap = newcap;
    return 1;
}

// 记录一个本地 fixup
open ls_bit64 fix_add:(ls_bit64)seg, off:(ls_bit64)off, sym:(ls_bit64)sym, symlen:(ls_bit64)symlen, pcend:(ls_bit64)pcend, len:(ls_bit64)len{
    ls_bit64 k = fix_n;
    or (k + 1 > fix_cap){ fix_grow:(k + 1); };
    ls_plat_store64:(fix_seg + k * 8), v:seg;
    ls_plat_store64:(fix_off + k * 8), v:off;
    ls_plat_store64:(fix_sym + k * 8), v:sym;
    ls_plat_store64:(fix_symlen + k * 8), v:symlen;
    ls_plat_store64:(fix_pcend + k * 8), v:pcend;
    ls_plat_store64:(fix_lenf + k * 8), v:len;
    ls_plat_store64:(fix_ty + k * 8), v:1;
    fix_n = k + 1;
    return 0;
}

// ★ 2026-12-26：把最后一条 fixup 的 reloc 类型改掉（call/jmp/jcc → 2=BRANCH）
open ls_bit64 fix_last_ty:(ls_bit64)t{
    or (fix_n <= 0) { return 0; };
    ls_plat_store64:(fix_ty + (fix_n - 1) * 8), v:t;
    return 0;
}

open ls_bit64 fix_n_g:(){ return fix_n; }

// 回填所有 fixup：对每个，若符号已定义则算值写入段；未定义转成外部 reloc
//   reloc type：4 字节 PC 相对→SIGNED(1)，8 字节绝对→UNSIGNED(0)
open ls_bit64 fix_apply:(){
    ls_bit64 k = 0;
    loop (; k < fix_n ; ; ;) {
        ls_bit64 seg   = ls_plat_load64:(fix_seg + k * 8);
        ls_bit64 off   = ls_plat_load64:(fix_off + k * 8);
        ls_bit64 sym   = ls_plat_load64:(fix_sym + k * 8);
        ls_bit64 slen  = ls_plat_load64:(fix_symlen + k * 8);
        ls_bit64 pcend = ls_plat_load64:(fix_pcend + k * 8);
        ls_bit64 flen  = ls_plat_load64:(fix_lenf + k * 8);
        ls_bit64 ok = sym_lookup_def:sym,nlen:slen;
        // ★ 2026-12-20：符号在「别的段」定义 → 不能就地算（最终地址由链接器定）
        //   改走重定位（和外部符号一样，addend=0；clang 对 .Lstr_0 就是这样）
        ls_bit64 xsect = 0;
        or (ok == 1){
            ls_bit64 ts = g_lbl_sect;
            or (ts != seg){ xsect = 1; };
        };
        or (ok == 1 && xsect == 0){
            ls_bit64 tgt = g_lbl_off;
            ls_bit64 val = tgt;
            // ★ 2026-12-17（R2）：ls_bit64 无符号，(pcend >= 0) 恒真 →
            //   所有 fixup 被当 PC 相对算。调用方用 (0-1) 作「绝对」标记，
            //   故这里判「非 0-1」才是 PC 相对。
            or (pcend != 0 - 1){ val = tgt - pcend; };   // PC 相对
            // 写回段 buf[off..off+flen)
            ls_bit64 base = sec_buf[seg];
            ls_bit64 j = 0;
            loop (; j < flen ; ; ;) {
                ls_bit64 sh = j * 8;
                ls_plat_store1:(base + off + j), v:((val >> sh) & 255);
                j = j + 1;
            };
        };
        or (ok == 0 || xsect == 1){
            // ★ 2026-12-21：跨段符号（已定义在别的段）→ 重定位，addend=0
            //   （原来仅 xsect → 走同路径，这里显式保留；reloc_add 的 sym 查找见下）
            // 外部符号 → 重定位
            // ★ 2026-12-17（第9步 R1/R5）：未定义符号必须先进符号表（N_UNDF|N_EXT），
            //   否则 write_relocs 的 sym_find 拿 -1 → symbolnum 越界（16777215 之类）。
            ls_bit64 idx = sym_ensure:sym,nlen:slen;
            ls_bit64 ty = 0;
            ls_bit64 le = 3;
            or (flen == 4){ ty = 1; le = 2; };   // SIGNED, len=2(4字节)
            or (flen == 4){ ty = ls_plat_load64:(fix_ty + k * 8); };
            reloc_add:seg, off:off, sym:sym, symlen:slen, ty:ty, len:le;
        };
        k = k + 1;
    };
    return 0;
}

open ls_bit64 sec_set_len:(ls_bit64)s, n:(ls_bit64)n{
    sec_len[s] = n;
    return 0;
}
// 当前编码器所在段位置同步：传入当前写指针，设为 text 段长
open ls_bit64 sec_sync_text:(ls_bit64)wptr{
    ls_bit64 base = sec_buf[SECT_TEXT];
    sec_len[SECT_TEXT] = wptr - base;
    return 0;
}

open ls_bit64 sym_mark_globl:(ls_bit64)idx{
    ls_plat_store64:(sym_globl + idx * 8), v:1;
    return 0;
}

// nm 是否以 (ptr,len) 前缀开头
open ls_bit64 str_has_prefix:(ls_bit64)pp, len:(ls_bit64)len, nm:(ls_bit64)nm{
    ls_bit64 i = 0;
    loop (; i < len ; ; ;) {
        ls_bit64 a = ls_plat_load1:(pp + i);
        ls_bit64 b = ls_plat_load1:(nm + i);
        or (a != b){ return 0; };
        i = i + 1;
    };
    return 1;
}
