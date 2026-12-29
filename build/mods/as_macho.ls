module as_macho;
import ls_platform;

// ============================================================
// Mach-O 64-bit 目标文件写出（MH_OBJECT）
//
// 结构：
//   mach_header_64 (32)
//   LC_SEGMENT_64  __TEXT { __text, __cstring, __const }  (72 + 3*80)
//   LC_SYMTAB      (24)
//   段数据：__text | __cstring(16对齐) | __const(8对齐)
//   重定位（每段各自一段 reloff）
//   符号表 nlist_64
//   字符串表
//
// 依赖 as_reloc 的段/符号/重定位模型。
// ============================================================

import as_reloc;


// 输出缓冲（整文件）
ls_bit64 mo_buf;
ls_bit64 mo_cap;
ls_bit64 mo_pos;

open ls_bit64 mo_reset:(ls_bit64)cap{
    mo_buf = ls_alloc:cap;
    mo_cap = cap;
    mo_pos = 0;
    return 0;
}

open ls_bit64 mo_u8:(ls_bit64)v{ ls_plat_store1:(mo_buf + mo_pos),v:v; mo_pos = mo_pos + 1; return 0; }
open ls_bit64 mo_u16:(ls_bit64)v{ mo_u8:(v & 255); mo_u8:((v>>8)&255); return 0; }
open ls_bit64 mo_u32:(ls_bit64)v{
    mo_u8:(v&255); mo_u8:((v>>8)&255); mo_u8:((v>>16)&255); mo_u8:((v>>24)&255); return 0;
}
open ls_bit64 mo_u64:(ls_bit64)v{
    mo_u8:(v&255); mo_u8:((v>>8)&255); mo_u8:((v>>16)&255); mo_u8:((v>>24)&255);
    mo_u8:((v>>32)&255); mo_u8:((v>>40)&255); mo_u8:((v>>48)&255); mo_u8:((v>>56)&255);
    return 0;
}
// 写定长名字（16 字节，不足补 0）
open ls_bit64 mo_name:(ls_bit64)p,(ls_bit64)len{
    ls_bit64 i = 0;
    loop (; i < len ; ; ;) { ls_bit64 ch=ls_plat_load1:(p + i); mo_u8:ch; i = i + 1; };
    loop (; i < 16 ; ; ;) { mo_u8:0; i = i + 1; };
    return 0;
}
// 字面量名（≤16 字节）
open ls_bit64 mo_nameLit:(ls_bit64)p,(ls_bit64)len{
    return mo_name:p,len:len;
}

open ls_bit64 mo_align_up:(ls_bit64)v,(ls_bit64)a{
    ls_bit64 r = v / a;
    or ((r * a) != v){ r = r + 1; };
    return r * a;
}

open ls_bit64 mo_pos_g:(){ return mo_pos; }
open ls_bit64 mo_buf_g:(){ return mo_buf; }

// 段 flags
open ls_bit64 sect_flags:(ls_bit64)s{
    or (s == 0){ return 0x80000400; };   // __text: PURE_INSTRUCTIONS|SOME_INSTRUCTIONS
    or (s == 1){ return 0x2; };          // __cstring: S_CSTRING_LITERALS
    or (s == 4){ return 0x1; };          // __bss: S_ZEROFILL
    return 0;                            // __const/__data/__proof/__lsfinger/__lsgdata: S_REGULAR
}

// 节名（6 个）
open ls_bit64 sect_name_ptr:(ls_bit64)s{
    ls_bit64 a="__text"; ls_bit64 b="__cstring"; ls_bit64 c="__const";
    ls_bit64 d="__data"; ls_bit64 e="__bss"; ls_bit64 f="__proof";
    ls_bit64 g="__lsfinger";
    ls_bit64 h="__lsgdata";
    ls_bit64 i2="__ls_ctor";
    or (s == 0){ return a; };
    or (s == 1){ return b; };
    or (s == 2){ return c; };
    or (s == 3){ return d; };
    or (s == 4){ return e; };
    or (s == 6){ return g; };
    or (s == 7){ return h; };
    or (s == 8){ return i2; };
    return f;
}
open ls_bit64 sect_name_len:(ls_bit64)s{
    or (s == 0){ return 6; };
    or (s == 1){ return 9; };
    or (s == 2){ return 7; };
    or (s == 3){ return 6; };
    or (s == 4){ return 5; };
    or (s == 6){ return 10; };
    or (s == 7){ return 9; };
    or (s == 8){ return 9; };
    return 7;
}

// 节所属段名（★ 2026-12-17 S5）：__text/__cstring/__proof → __TEXT；__const/__data/__bss → __DATA
open ls_bit64 sect_seg_ptr:(ls_bit64)s{
    ls_bit64 tt="__TEXT"; ls_bit64 dd="__DATA";
    or (s == 0){ return tt; };
    or (s == 1){ return tt; };
    or (s == 5){ return tt; };   // __proof
    or (s == 6){ return tt; };   // __lsfinger（2026-12-20）
    return dd;                   // __const/__data/__bss → __DATA
}
open ls_bit64 sect_seg_len:(ls_bit64)s{
    or (s == 0){ return 6; };
    or (s == 1){ return 6; };
    or (s == 5){ return 6; };
    return 6;
}

// ============================================================
// 主写出：把 as_reloc 的段/符号/重定位 打包成 `.o`
//   返回文件总长；文件内容在 mo_buf[0..len)
// ★ 2026-12-17（S5）：两个 LC_SEGMENT_64 —— __TEXT{__text,__cstring,__proof}
//                     + __DATA{__const,__data,__bss}
// ============================================================

// 节是否存在：text 恒真，其余按 len>0（bss 只按 len）
open ls_bit64 sect_has:(ls_bit64)s{
    or (s == 0){ return 1; };
    ls_bit64 l = sec_len_g:s;
    or (l > 0){ return 1; };
    return 0;
}

// 给节分配「全局节号」：按 0..5 顺序，只数存在的节（写 nlist 的 n_sect 用）
// ★ 2026-12-26：节号顺序必须与 macho_write 里 write_section 的实际写入顺序一致
//   （0 text, 1 cstring, 5 proof, 6 finger, 2 const, 3 data, 8 ctor, 7 gdata, 4 bss）
//   以前按 0..s 数值顺序数 → 有 ctor 段（8）时 gdata(7)/ctor(8) 的 n_sect 错位
//   （符号被记到别的节 → __ls_ctor_begin 进了 __lsgdata）
ls_bit64 sect_order_g = 0;

open ls_bit64 sect_order_init:(){
    or (sect_order_g != 0) { return 0; };
    ls_bit64 t = ls_alloc:72;
    ls_plat_store64:(t + 0), v:0;
    ls_plat_store64:(t + 8), v:1;
    ls_plat_store64:(t + 16), v:5;
    ls_plat_store64:(t + 24), v:6;
    ls_plat_store64:(t + 32), v:2;
    ls_plat_store64:(t + 40), v:3;
    ls_plat_store64:(t + 48), v:8;
    ls_plat_store64:(t + 56), v:7;
    ls_plat_store64:(t + 64), v:4;
    sect_order_g = t;
    return 0;
}

open ls_bit64 sect_index_of:(ls_bit64)s{
    sect_order_init:;
    ls_bit64 k = 0; ls_bit64 acc = 0;
    loop (; k < 9 ; ; ;) {
        ls_bit64 si = ls_plat_load64:(sect_order_g + k * 8);
        ls_bit64 h = sect_has:si;
        or (h == 1){ acc = acc + 1; };
        or (si == s){ return acc; };
        k = k + 1;
    };
    return acc;   // 1-based（Mach-O 节号从 1 起）
}

open ls_bit64 macho_write:(){
    // ---- 计算各段布局 ----
    ls_bit64 tlen = sec_len_g:0;
    ls_bit64 clen = sec_len_g:1;
    ls_bit64 klen = sec_len_g:2;
    ls_bit64 dlen = sec_len_g:3;
    ls_bit64 blen = sec_len_g:4;
    ls_bit64 plen = sec_len_g:5;
    ls_bit64 flen = sec_len_g:6;
    ls_bit64 glen = sec_len_g:7;
    ls_bit64 ctlen = sec_len_g:8;

    ls_bit64 has_f = 0; or (flen > 0){ has_f = 1; };
    ls_bit64 has_c = 0; or (clen > 0){ has_c = 1; };
    ls_bit64 has_k = 0; or (klen > 0){ has_k = 1; };
    ls_bit64 has_d = 0; or (dlen > 0){ has_d = 1; };
    ls_bit64 has_b = 0; or (blen > 0){ has_b = 1; };
    ls_bit64 has_p = 0; or (plen > 0){ has_p = 1; };
    ls_bit64 has_g = 0; or (glen > 0){ has_g = 1; };
    ls_bit64 has_ct = 0; or (ctlen > 0){ has_ct = 1; };

    // __TEXT 节的「文件先后」：text, cstring, proof
    ls_bit64 has_t = 1;
    ls_bit64 nsec_t = has_t + has_c + has_p + has_f;
    // __DATA 节：const, data, bss
    ls_bit64 nsec_d = has_k + has_d + has_ct + has_b + has_g;
    ls_bit64 has_data_seg = 0; or (nsec_d > 0){ has_data_seg = 1; };
    // ★ 2026-12-23：MH_OBJECT 里 clang 的 ld 只认「一个 LC_SEGMENT_64」。
    //   原来我们写 2 个（__TEXT + __DATA）→ ld 报
    //   "more than one LC_SEGMENT found in object file"。
    //   改法：所有节都塞进同一个 LC_SEGMENT_64（clang 同款：段名留空、nsec = nsec_t + nsec_d）。
    ls_bit64 nsec_all = nsec_t + nsec_d;

    // 头 + 命令大小
    ls_bit64 hdr_sz = 32;
    ls_bit64 seg_cmd_sz = 72 + nsec_all * 80;
    ls_bit64 data_cmd_sz = 0;
    ls_bit64 symtab_cmd_sz = 24;
    // ★ 2026-12-17（第10步 R6）：LC_DYSYMTAB（clang 同款，80 字节）
    ls_bit64 dysymtab_cmd_sz = 80;
    // ★ 2026-12-17（第11步 R7）：LC_BUILD_VERSION（clang 同款，24 字节，platform 1 minos 13.0）
    ls_bit64 buildver_cmd_sz = 24;
    ls_bit64 cmds_sz = seg_cmd_sz + data_cmd_sz + symtab_cmd_sz + dysymtab_cmd_sz + buildver_cmd_sz;
    ls_bit64 ncmds = 2;
    ncmds = ncmds + 2;   // + LC_DYSYMTAB + LC_BUILD_VERSION
    ls_bit64 data_start = hdr_sz + cmds_sz;

    // ---- __TEXT 节的数据偏移 ----
    ls_bit64 t_off = mo_align_up:data_start,a:16;
    ls_bit64 t_vmsz = mo_align_up:tlen,a:16;   or (t_vmsz == 0){ t_vmsz = 16; };
    ls_bit64 cur = t_off + t_vmsz;
    ls_bit64 c_off = 0; ls_bit64 c_vmsz = 0;
    or (has_c == 1){ c_off = mo_align_up:cur,a:16; c_vmsz = mo_align_up:clen,a:16; cur = c_off + c_vmsz; };
    ls_bit64 p_off = 0; ls_bit64 p_vmsz = 0;
    or (has_p == 1){ p_off = mo_align_up:cur,a:8; p_vmsz = mo_align_up:plen,a:8; cur = p_off + p_vmsz; };
    ls_bit64 f_off = 0; ls_bit64 f_vmsz = 0;
    or (has_f == 1){ f_off = mo_align_up:cur,a:8; f_vmsz = mo_align_up:flen,a:8; cur = f_off + f_vmsz; };
    ls_bit64 text_seg_end = cur;

    // ---- __DATA 节的数据偏移 ----
    //   bss 不占文件（offset=0, size>0），但占 vmsize
    ls_bit64 k_off = 0; ls_bit64 k_vmsz = 0;
    ls_bit64 d_off = 0; ls_bit64 d_vmsz = 0;
    ls_bit64 data_seg_distinct = text_seg_end;   // __DATA 段起始文件偏移
    ls_bit64 dcur = data_seg_distinct;
    or (has_k == 1){ k_off = mo_align_up:dcur,a:8; k_vmsz = mo_align_up:klen,a:8; dcur = k_off + k_vmsz; };
    or (has_d == 1){ d_off = mo_align_up:dcur,a:8; d_vmsz = mo_align_up:dlen,a:8; dcur = d_off + d_vmsz; };
    ls_bit64 ct_off = 0; ls_bit64 ct_vmsz = 0;
    or (has_ct == 1){ ct_off = mo_align_up:dcur,a:8; ct_vmsz = mo_align_up:ctlen,a:8; dcur = ct_off + ct_vmsz; };
    ls_bit64 g_off = 0; ls_bit64 g_vmsz = 0;
    or (has_g == 1){ g_off = mo_align_up:dcur,a:8; g_vmsz = mo_align_up:glen,a:8; dcur = g_off + g_vmsz; };
    ls_bit64 data_file_end = dcur;            // 文件里 data 段结束（不含 bss）
    ls_bit64 b_vmsz = 0;
    or (has_b == 1){ b_vmsz = mo_align_up:blen,a:8; };
    ls_bit64 data_end = dcur;
    //  __DATA/filesize 只算到 data_file_end（bss 不占文件），vmsize 再加上 b_vmsz。

    // 重定位区（每节自己的重定位条目，8 字节一条）
    ls_bit64 nr_t = count_reloc_sect:0;
    ls_bit64 nr_c = count_reloc_sect:1;
    ls_bit64 nr_k = count_reloc_sect:2;
    ls_bit64 nr_d = count_reloc_sect:3;
    ls_bit64 nr_p = count_reloc_sect:5;
    ls_bit64 nr_g = count_reloc_sect:7;
    ls_bit64 nr_ct = count_reloc_sect:8;
    ls_bit64 rl_t_off = 0; ls_bit64 rl_c_off = 0; ls_bit64 rl_k_off = 0;
    ls_bit64 rl_d_off = 0; ls_bit64 rl_p_off = 0; ls_bit64 rl_g_off = 0; ls_bit64 rl_ct_off = 0;
    ls_bit64 rpos = data_end;
    or (nr_t > 0){ rl_t_off = rpos; rpos = rpos + nr_t * 8; };
    or (nr_c > 0){ rl_c_off = rpos; rpos = rpos + nr_c * 8; };
    or (nr_k > 0){ rl_k_off = rpos; rpos = rpos + nr_k * 8; };
    or (nr_d > 0){ rl_d_off = rpos; rpos = rpos + nr_d * 8; };
    or (nr_p > 0){ rl_p_off = rpos; rpos = rpos + nr_p * 8; };
    or (nr_ct > 0){ rl_ct_off = rpos; rpos = rpos + nr_ct * 8; };
    or (nr_g > 0){ rl_g_off = rpos; rpos = rpos + nr_g * 8; };
    ls_bit64 reloc_end = rpos;

    // 符号表
    ls_bit64 nsyms = sym_n_g:;
    ls_bit64 symoff = mo_align_up:reloc_end,a:8;
    ls_bit64 symtab_sz = nsyms * 16;
    ls_bit64 stroff = symoff + symtab_sz;
    ls_bit64 strsz = 1;
    ls_bit64 si = 0;
    loop (; si < nsyms ; ; ;) {
        strsz = strsz + (sym_len_g:si) + 1;
        si = si + 1;
    };
    ls_bit64 total = stroff + strsz;

    // ---- 开始写 ----
    mo_reset:(total + 64);

    mo_u32:0xFEEDFACF;       // magic
    mo_u32:0x01000007;       // cputype x86_64
    mo_u32:0x00000003;       // cpusubtype
    mo_u32:0x00000001;       // filetype MH_OBJECT
    mo_u32:ncmds;            // ncmds
    mo_u32:cmds_sz;          // sizeofcmds
    mo_u32:0;                // flags
    mo_u32:0;                // reserved

    // ---- LC_SEGMENT_64（唯一一个）：clang 同款，段名留空 ----
//   ★ 2026-12-23：MH_OBJECT 只能有 1 个 LC_SEGMENT_64（ld 否则报
    //   "more than one LC_SEGMENT found in object file"）。
    //   所有节（__text/__cstring/__proof/__const/__data/__bss/__lsgdata/__lsfinger）
    //   都挂在同一个 segment 下，段内 vmaddr 连续排。
    mo_u32:0x19;             // cmd LC_SEGMENT_64
    mo_u32:seg_cmd_sz;       // cmdsize
    ls_bit64 segname=""; mo_name:segname,len:0;   // MH_OBJECT 段名留空（clang 同款）
    mo_u64:0;                // vmaddr
    ls_bit64 seg_vmsz = (data_end - t_off) + b_vmsz;
    or (seg_vmsz == 0){ seg_vmsz = text_seg_end - t_off; };
    mo_u64:seg_vmsz;         // vmsize（含 bss）
    mo_u64:t_off;            // fileoff
    mo_u64:(data_end - t_off);   // filesize（bss 不占文件）
    mo_u32:7;                // maxprot rwx
    mo_u32:7;                // initprot
    mo_u32:nsec_all;         // nsects（TEXT + DATA 全算）
    mo_u32:0;                // flags

    ls_bit64 vm_t = 0;
    write_section:0, vmaddr:vm_t, foff:t_off, sz:tlen, palign:4, reloff:rl_t_off, nrel:nr_t;
    ls_bit64 vm_c = t_vmsz;
    or (has_c == 1){ write_section:1, vmaddr:vm_c, foff:c_off, sz:clen, palign:4, reloff:rl_c_off, nrel:nr_c; };
    ls_bit64 vm_p = vm_c + c_vmsz;
    or (has_p == 1){ write_section:5, vmaddr:vm_p, foff:p_off, sz:plen, palign:3, reloff:rl_p_off, nrel:nr_p; };
    ls_bit64 vm_f = vm_p + p_vmsz;
    or (has_f == 1){ write_section:6, vmaddr:vm_f, foff:f_off, sz:flen, palign:3, reloff:0, nrel:0; };

    // ---- DATA 节也挂在同一个 segment 下（vmaddr 从上一节 vmaddr 末端继续）----
    ls_bit64 vm_base_d = vm_f + f_vmsz;
    ls_bit64 vm_k = vm_base_d;
    ls_bit64 vm_d = vm_k + k_vmsz;
    ls_bit64 vm_b = vm_d;
    or (has_k == 1){
        write_section:2, vmaddr:vm_k, foff:k_off, sz:klen, palign:3, reloff:rl_k_off, nrel:nr_k;
        vm_b = vm_k + k_vmsz;
    };
    or (has_d == 1){
        write_section:3, vmaddr:vm_d, foff:d_off, sz:dlen, palign:3, reloff:rl_d_off, nrel:nr_d;
        vm_b = vm_d + d_vmsz;
    };
    ls_bit64 vm_ct = vm_b;
    or (has_ct == 1){
        write_section:8, vmaddr:vm_ct, foff:ct_off, sz:ctlen, palign:3, reloff:rl_ct_off, nrel:nr_ct;
        vm_b = vm_ct + ct_vmsz;
    };
    ls_bit64 vm_g = vm_b;
    or (has_g == 1){
        write_section:7, vmaddr:vm_g, foff:g_off, sz:glen, palign:3, reloff:rl_g_off, nrel:nr_g;
        vm_b = vm_g + g_vmsz;
    };
    or (has_b == 1){
        write_section_bss:4, vmaddr:vm_b, sz:blen, palign:0;
    };

    // ---- ★ 2026-12-17（第11步 R7）LC_BUILD_VERSION ----
    //   clang 同款：cmd 0x32 / cmdsize 24 / platform 1 (macOS) / minos 13.0 (0x000D0000) / sdk 0 / ntools 0
    mo_u32:0x32;             // cmd LC_BUILD_VERSION
    mo_u32:24;               // cmdsize
    mo_u32:1;                // platform = macOS
    mo_u32:0x000D0000;       // minos 13.0
    mo_u32:0;                // sdk n/a
    mo_u32:0;                // ntools 0

    // ---- LC_SYMTAB ----
    mo_u32:0x2;
    mo_u32:24;
    mo_u32:symoff;
    mo_u32:nsyms;
    mo_u32:stroff;
    mo_u32:strsz;

    // ---- ★ 2026-12-17（第10步 R6）LC_DYSYMTAB ----
    //   clang 同款：ilocalsym=nlocalsym=0 / iextdefsym=0 / nextdefsym=定义且 globl 的符号数
    //               iundefsym=nextdefsym / nundefsym=未定义符号数 / 其余 tab 段全 0
    ls_bit64 n_locals = 0;
    ls_bit64 n_extdef = 0;
    ls_bit64 n_undef = 0;
    ls_bit64 sj = 0;
    loop (; sj < nsyms ; ; ;) {
        ls_bit64 d = sym_defined_g:sj;
        ls_bit64 gl = sym_globl_g:sj;
        or (d == 1 && gl == 1){ n_extdef = n_extdef + 1; };
        or (d == 1 && gl == 0){ n_locals = n_locals + 1; };
        or (d == 0){ n_undef = n_undef + 1; };
        sj = sj + 1;
    };
    mo_u32:0x0b;              // cmd LC_DYSYMTAB
    mo_u32:80;                // cmdsize
    mo_u32:0;                 // ilocalsym
    mo_u32:n_locals;          // nlocalsym
    mo_u32:n_locals;          // iextdefsym
    mo_u32:n_extdef;          // nextdefsym
    mo_u32:(n_locals + n_extdef);  // iundefsym
    mo_u32:n_undef;           // nundefsym
    mo_u32:0; mo_u32:0;       // tocoff, ntoc
    mo_u32:0; mo_u32:0;       // modtaboff, nmodtab
    mo_u32:0; mo_u32:0;       // extrefsymoff, nextrefsyms
    mo_u32:0; mo_u32:0;       // indirectsymoff, nindirectsyms
    mo_u32:0; mo_u32:0;       // extreloff, nextrel
    mo_u32:0; mo_u32:0;       // locreloff, nlocrel

    // ---- 段数据填充 ----
    pad_to:t_off;
    copy_section:0;
    pad_to:(t_off + t_vmsz);
    or (has_c == 1){ pad_to:c_off; copy_section:1; pad_to:(c_off + c_vmsz); };
    or (has_p == 1){ pad_to:p_off; copy_section:5; pad_to:(p_off + p_vmsz); };
    or (has_f == 1){ pad_to:f_off; copy_section:6; pad_to:(f_off + f_vmsz); };
    or (has_k == 1){ pad_to:k_off; copy_section:2; pad_to:(k_off + k_vmsz); };
    or (has_d == 1){ pad_to:d_off; copy_section:3; pad_to:(d_off + d_vmsz); };
    // ★ 2026-12-26：补 __ls_ctor 段内容（之前 write_section:8 写了描述符但没拷贝字节 → 整节全 0）
    or (has_ct == 1){ pad_to:ct_off; copy_section:8; pad_to:(ct_off + ct_vmsz); };
    or (has_g == 1){ pad_to:g_off; copy_section:7; pad_to:(g_off + g_vmsz); };

    // ---- 重定位 ----
    or (nr_t > 0){ pad_to:rl_t_off; write_relocs:0; };
    or (nr_c > 0){ pad_to:rl_c_off; write_relocs:1; };
    or (nr_k > 0){ pad_to:rl_k_off; write_relocs:2; };
    or (nr_d > 0){ pad_to:rl_d_off; write_relocs:3; };
    or (nr_p > 0){ pad_to:rl_p_off; write_relocs:5; };
    or (nr_ct > 0){ pad_to:rl_ct_off; write_relocs:8; };
    or (nr_g > 0){ pad_to:rl_g_off; write_relocs:7; };

    // ---- 符号表 / 字符串表 ----
    pad_to:symoff;
    write_symtab:;
    pad_to:stroff;
    write_strtab:;

    return total;
}

// 写一个 section header（80 字节）；vmaddr=段内地址(从0)，foff=文件偏移
open ls_bit64 write_section:(ls_bit64)s,(ls_bit64)vmaddr,(ls_bit64)foff,(ls_bit64)sz,(ls_bit64)palign,(ls_bit64)reloff,(ls_bit64)nrel{
    ls_bit64 nm = sect_name_ptr:s; ls_bit64 nl = sect_name_len:s;
    mo_name:nm,len:nl;
    ls_bit64 sg = sect_seg_ptr:s; mo_name:sg,len:6;
    mo_u64:vmaddr;           // addr（段内 vaddr，从 0 起）
    mo_u64:sz;               // size
    mo_u32:foff;             // offset
    mo_u32:palign;           // align
    mo_u32:reloff;           // reloff
    mo_u32:nrel;             // nreloc
    ls_bit64 ff=sect_flags:s; mo_u32:ff;     // flags
    mo_u32:0; mo_u32:0; mo_u32:0;
    return 0;
}

// __bss：S_ZEROFILL，offset=0（不占文件）
open ls_bit64 write_section_bss:(ls_bit64)s,(ls_bit64)vmaddr,(ls_bit64)sz,(ls_bit64)palign{
    ls_bit64 nm = sect_name_ptr:s; ls_bit64 nl = sect_name_len:s;
    mo_name:nm,len:nl;
    ls_bit64 sg = sect_seg_ptr:s; mo_name:sg,len:6;
    mo_u64:vmaddr;
    mo_u64:sz;
    mo_u32:0;                // offset = 0 (zerofill)
    mo_u32:palign;
    mo_u32:0;                // reloff
    mo_u32:0;                // nreloc
    ls_bit64 ff=sect_flags:s; mo_u32:ff;     // 0x1 S_ZEROFILL
    mo_u32:0; mo_u32:0; mo_u32:0;
    return 0;
}

// pad 到目标偏移（写 0）
open ls_bit64 pad_to:(ls_bit64)target{
    loop (; mo_pos < target ; ; ;) { mo_u8:0; };
    return 0;
}

// 把段 s 的原始字节拷到输出
open ls_bit64 copy_section:(ls_bit64)s{
    ls_bit64 len = sec_len_g:s;
    ls_bit64 b = sec_buf_g:s;
    ls_bit64 i = 0;
    loop (; i < len ; ; ;) { ls_bit64 ch=ls_plat_load1:(b + i); mo_u8:ch; i = i + 1; };
    return 0;
}

// 某段的 reloc 条数
open ls_bit64 count_reloc_sect:(ls_bit64)s{
    ls_bit64 k = 0; ls_bit64 c = 0;
    ls_bit64 rn = reloc_n_g:;
    loop (; k < rn ; ; ;) {
        ls_bit64 rs = reloc_sect_g:k;
        or (rs == s){ c = c + 1; };
        k = k + 1;
    };
    return c;
}

// 写某段的 reloc 条目（按出现顺序）
//   r_info（Mach-O x86_64 小端位域，见 XNU loader.h）：
//     bit0-23 r_symbolnum | bit24 r_pcrel | bit25-26 r_length
//     bit27 r_extern | bit28-31 r_type
open ls_bit64 write_relocs:(ls_bit64)s{
    ls_bit64 k = 0;
    ls_bit64 rn = reloc_n_g:;
    loop (; k < rn ; ; ;) {
        ls_bit64 rs = reloc_sect_g:k;
        or (rs == s){
            ls_bit64 off = reloc_off_g:k;
            ls_bit64 sym = reloc_sym_g:k;
            ls_bit64 sl  = reloc_symlen_g:k;
            ls_bit64 ty  = reloc_type_g:k;
            ls_bit64 len = reloc_len_g:k;
            // 找符号序号（符号表索引）
            ls_bit64 sidx = sym_find:sym,nlen:sl;
            // ★ 2026-12-17（第9步 R1/R5）：未定义符号表里没 → 越界，兜底补登记
            //   （正常路径 fix_apply 已 sym_ensure，这里只是保险）
            or (sidx < 0){
                sidx = sym_add:sym,nlen:sl;
            };
            // ★ 2026-12-21：symbolnum 语义按 Mach-O 规范分两种：
            //   extern=0 → symbolnum = 目标节号（1-based，Mach-O 原节号）
            //   extern=1 → symbolnum = 排序后 symtab 索引（原路径）
            //   ★ 关键：判「目标节是否就是本 reloc 所在节」时：
            //       - 同节（sl_sect == s）才可以用节内形式（extern=0）
            //       - 跨节（如 __text 引用 __lsgdata / __cstring）必须走 extern=1 + 符号表索引，
            //         否则 LSL 的 segment-based 路径会按「本 obj 该节」直接算地址，读不到符号 table
            //   所以这里：只有 sl_sect == s 才写 extern=0；其余一律 extern=1。
            ls_bit64 sl_def = sym_defined_g:sidx;
            ls_bit64 sl_sect = sym_sect_g:sidx;
            sidx = sym_sorted_pos:sidx;
            // pcrel：SIGNED/BRANCH 为 PC 相对；UNSIGNED 否
            ls_bit64 pcrel = 0;
            or (ty == 1 || ty == 2){ pcrel = 1; };
            ls_bit64 ext = 1;
            ls_bit64 snum = sidx;
            or (sl_def == 1 && sl_sect == s){
                ext = 0;
                snum = sect_index_of:sl_sect;
            };
            ls_bit64 info = (ty << 28) + (ext << 27) + (len << 25) + (pcrel << 24) + snum;
            mo_u32:off;      // r_address
            mo_u32:info;     // r_info
        };
        k = k + 1;
    };
    return 0;
}

// 写符号表：nlist_64
//   n_strx(u32) n_type(u8) n_sect(u8) n_desc(u16) n_value(u64)
//   外部定义：n_type = N_SECT(0x0e) | N_EXT(0x01) = 0x0f
//   外部引用：n_type = N_UNDF(0x00) | N_EXT(0x01) = 0x01
// ★ 2026-12-17（第12步 R8）：nlist 必须按 Mach-O 规范排序 —— locals → extdef → undef
//   （LC_DYSYMTAB 的 ilocalsym/nlocalsym/iextdefsym/nextdefsym/iundefsym 靠这个顺序）
//   返回符号 k 的「排序类别」：0=local(defined,非globl) 1=extdef(defined+globl) 2=undef
open ls_bit64 sym_order:(ls_bit64)k{
    ls_bit64 df = sym_defined_g:k;
    ls_bit64 gl = sym_globl_g:k;
    or (df == 0){ return 2; };
    or (gl == 1){ return 1; };
    return 0;
}

// 排序后的第 ord 个符号的原始索引
open ls_bit64 sym_sorted:(ls_bit64)ord{
    ls_bit64 nsyms = sym_n_g:;
    ls_bit64 hit = 0;
    ls_bit64 k = 0;
    ls_bit64 pass = 0;
    loop (; pass < 3 ; ; ;) {
        k = 0;
        loop (; k < nsyms ; ; ;) {
            ls_bit64 c = sym_order:k;
            or (c == pass){
                or (hit == ord){ return k; };
                hit = hit + 1;
            };
            k = k + 1;
        };
        pass = pass + 1;
    };
    return 0;
}

// ★ 2026-12-20：某节在 .o 里的「节 addr」（与写 section header 时的 vm_* 同算法）
//   nlist 的 n_value 要用 节addr + 节内偏移（clang 同款；LSL 的 sym_assign_addrs 按这个算）
open ls_bit64 sect_va:(ls_bit64)s{
    ls_bit64 tlen = sec_len_g:0;
    ls_bit64 clen = sec_len_g:1;
    ls_bit64 klen = sec_len_g:2;
    ls_bit64 dlen = sec_len_g:3;
    ls_bit64 plen = sec_len_g:5;
    ls_bit64 flen = sec_len_g:6;
    ls_bit64 glen = sec_len_g:7;
    ls_bit64 ctlen = sec_len_g:8;
    ls_bit64 has_c = 0; or (clen > 0){ has_c = 1; };
    ls_bit64 has_p = 0; or (plen > 0){ has_p = 1; };
    ls_bit64 has_g = 0; or (glen > 0){ has_g = 1; };
    ls_bit64 has_ct = 0; or (ctlen > 0){ has_ct = 1; };
    ls_bit64 has_k = 0; or (klen > 0){ has_k = 1; };
    ls_bit64 has_d = 0; or (dlen > 0){ has_d = 1; };
    ls_bit64 has_f = 0; or (flen > 0){ has_f = 1; };
    ls_bit64 vm_t = 0;
    ls_bit64 t_vmsz = mo_align_up:tlen,a:16;   or (t_vmsz == 0){ t_vmsz = 16; };
    ls_bit64 vm_c = t_vmsz;
    ls_bit64 c_vmsz = 0; or (has_c == 1){ c_vmsz = mo_align_up:clen,a:16; };
    ls_bit64 vm_p = vm_c + c_vmsz;
    ls_bit64 p_vmsz = 0; or (has_p == 1){ p_vmsz = mo_align_up:plen,a:8; };
    ls_bit64 vm_f = vm_p + p_vmsz;
    // ★ 2026-12-23：合并成一个 segment 后，DATA 节的 vmaddr 从 TEXT 末尾接着排
    //   （与 macho_write 里 vm_base_d = vm_f + f_vmsz 保持一致）
    ls_bit64 f_vmsz = 0; or (has_f == 1){ f_vmsz = mo_align_up:flen,a:8; };
    ls_bit64 vm_k = vm_f + f_vmsz;
    ls_bit64 k_vmsz = 0; or (has_k == 1){ k_vmsz = mo_align_up:klen,a:8; };
    ls_bit64 vm_d = vm_k + k_vmsz;
    ls_bit64 d_vmsz = 0; or (has_d == 1){ d_vmsz = mo_align_up:dlen,a:8; };
    ls_bit64 vm_b = vm_d + d_vmsz;
    // ★ 2026-12-21：按 write_section 的真实顺序算（ctor 在 gdata 前）
    ls_bit64 ct_vmsz = 0; or (has_ct == 1){ ct_vmsz = mo_align_up:ctlen,a:8; };
    ls_bit64 vm_ct = vm_b;
    ls_bit64 g_vmsz = 0; or (has_g == 1){ g_vmsz = mo_align_up:glen,a:8; };
    ls_bit64 vm_g = vm_ct + ct_vmsz;
    ls_bit64 vm_bss = vm_g + g_vmsz;
    or (s == 0){ return vm_t; };
    or (s == 1){ return vm_c; };
    or (s == 2){ return vm_k; };
    or (s == 3){ return vm_d; };
    or (s == 4){ return vm_bss; };
    or (s == 5){ return vm_p; };
    or (s == 7){ return vm_g; };
    or (s == 8){ return vm_ct; };
    return vm_f;
}

// ★ 2026-12-20：原始符号索引 → 排序后位置（symtab 按 locals/extdef/undef 排序写）
//   reloc 的 r_symbolnum 必须用排序后的索引（否则跨节引用会指错符号）
// ★ 2026-12-24 性能修复：原实现每个 raw 都跑 O(n) 的 sym_sorted（内部又扫 3*n）→
//   write_relocs 每条 reloc 调一次 → O(R*n²)（20000 行 15 秒的根因）。
//   改成懒建一次「raw → ord」映射表（O(n) 桶排），之后查表 O(1)。
ls_bit64 sym_pos_tab;
ls_bit64 sym_pos_n;
open ls_bit64 sym_pos_build:(){
    ls_bit64 nsyms = sym_n_g:;
    sym_pos_tab = ls_alloc:(nsyms * 8 + 8);
    ls_bit64 hit = 0;
    ls_bit64 pass = 0;
    loop (; pass < 3 ; ; ;) {
        ls_bit64 k = 0;
        loop (; k < nsyms ; ; ;) {
            ls_bit64 c = sym_order:k;
            or (c == pass){
                ls_plat_store64:(sym_pos_tab + k * 8), v:hit;
                hit = hit + 1;
            };
            k = k + 1;
        };
        pass = pass + 1;
    };
    sym_pos_n = nsyms;
    return 0;
}

open ls_bit64 sym_sorted_pos:(ls_bit64)raw{
    ls_bit64 nsyms = sym_n_g:;
    or (sym_pos_n != nsyms){ sym_pos_build:; };
    or (raw < 0){ return raw; };
    or (raw >= nsyms){ return raw; };
    return ls_plat_load64:(sym_pos_tab + raw * 8);
}

open ls_bit64 write_symtab:(){
    ls_bit64 nsyms = sym_n_g:;
    ls_bit64 strx = 1;   // 字符串表索引 0 留给空串；逐符号 +len+1（顺序与 strtab 一致）
    ls_bit64 o = 0;
    loop (; o < nsyms ; ; ;) {
        ls_bit64 k = sym_sorted:o;
        ls_bit64 df = sym_defined_g:k;
        ls_bit64 gl = sym_globl_g:k;
        ls_bit64 sect = sym_sect_g:k;
        ls_bit64 off = sym_off_g:k;
        ls_bit64 ntype = 0;
        ls_bit64 nvalue = 0;
        ls_bit64 nsect = 0;
        or (df == 1){
            ntype = 0x0e;               // N_SECT
            nsect = sect_index_of:sect; // ★ S5：按「存在的节」全局编号（1-based）
            nvalue = off;
            // ★ 2026-12-20：n_value = 节 addr + 节内偏移（clang 同款）
            ls_bit64 sva0 = sect_va:sect;
            nvalue = (sva0 + off);

            or (gl == 1){ ntype = 0x0f; };   // |N_EXT
        };
        or (df == 0){
            ntype = 0x01;               // N_UNDF|N_EXT
        };
        mo_u32:strx;
        mo_u8:ntype;
        mo_u8:nsect;
        mo_u16:0;                       // n_desc
        mo_u64:nvalue;
        strx = strx + (sym_len_g:k) + 1;
        o = o + 1;
    };
    return 0;
}

open ls_bit64 write_strtab:(){
    mo_u8:0;   // 索引 0
    ls_bit64 nsyms = sym_n_g:;
    ls_bit64 o = 0;
    loop (; o < nsyms ; ; ;) {
        ls_bit64 k = sym_sorted:o;
        ls_bit64 nm = sym_name_g:k;
        ls_bit64 sl = sym_len_g:k;
        ls_bit64 i = 0;
        loop (; i < sl ; ; ;) { ls_bit64 ch=ls_plat_load1:(nm + i); mo_u8:ch; i = i + 1; };
        mo_u8:0;
        o = o + 1;
    };
    return 0;
}
