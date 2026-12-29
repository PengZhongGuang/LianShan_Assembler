module as_main;
import ls_platform;

// 连山汇编器 LSA —— 主流程
//   LSA <input.json> -o <output.o> [-v]
//   读 JSON(契约 docs/汇编器开发文档.md §4) → 解码 → 编码 → 写 Mach-O .o
//
// 输出/错误走平台层 ls_plat_write（lslib 原生，不依赖 baselib 打印）。

import as_json;
import as_reg;
import as_enc;
import as_reloc;
import as_decode;
import as_lower;
import as_macho;
import as_stext;
import as_lsa;


open const ls_bit64 LSA_EXIT_OK = 0;
open const ls_bit64 LSA_EXIT_USAGE = 2;
open const ls_bit64 LSA_EXIT_IO = 3;
open const ls_bit64 LSA_EXIT_DECODE = 4;

// 把 NUL 结尾串写到 fd
open ls_bit64 as_write:(ls_bit64)fd,s:(ls_bit8 *)sp{
    ls_bit64 ss = sp;
    ls_bit64 n = ls_plat_strlen:ss;
    ls_plat_write:fd,buf:ss,n:n;
    return 0;
}

open ls_bit64 las_usage:(){
    as_write:2,s:"usage: LSA <input.json> -o <output.o> [-v]\n";
    return LSA_EXIT_USAGE;
}

// 字符串相等
open ls_bit64 as_streq:(ls_bit64)a,(ls_bit8 *)bp{
    ls_bit64 b = bp;
    ls_bit64 i = 0;
    loop (; ; ; ;) {
        ls_bit64 ca = ls_plat_load1:(a + i);
        ls_bit64 cb = ls_plat_load1:(b + i);
        or (ca != cb){ return 0; };
        or (ca == 0){ return 1; };
        i = i + 1;
    };
    return 0;
}

// 读整个文件到内存（返回 buf ptr，NUL 结尾）；失败返回 0
// ★ 2026-12-19（P1）：容量按文件实际大小算（lseek 到末尾取 size），不再写死 1 MiB。
//   写死 1MiB 时 >1MiB 的文件只读前半截，JSON 解析到 buf 尾 NUL 后游标不动 → 死循环。
open ls_bit64 las_load:(ls_bit64)path{
    ls_bit64_symbol fd = ls_plat_open:path,flags:0,mode:0;
    or (fd < 0){ return 0; };
    ls_bit64 fsz = ls_plat_lseek:fd,off:0,whence:2;
    or (fsz < 0){ ls_plat_close:fd; return 0; };
    ls_plat_lseek:fd,off:0,whence:0;
    ls_bit64 cap = fsz + 1;      // +1 给 NUL 结尾
    or (cap < 64){ cap = 64; };
    ls_bit64 buf = ls_alloc:cap;
    ls_bit64_symbol n = ls_plat_read:fd,buf:buf,n:fsz;
    ls_plat_close:fd;
    or (n < 0){ return 0; };
    ls_plat_store1:(buf + n),v:0;
    return buf;
}

// ★ 2026-12-23（定案 F）：从 stdin(fd 0) 读全部内容到内存（NUL 结尾）
//   第二种吃法：编译器直接 pipe 喂 LSA（无中间 .lsa 文件）。
//   做法：按块读进临时 arena 缓冲，读完后搬到精确大小块（避免 1MB 上限）。
//   返回 buf ptr；失败 0。out_len_p 非 0 时写入字节数。
open ls_bit64 las_load_stdin:(ls_bit64)out_len_p{
    ls_bit64 cap0 = 1048576;
    ls_bit64 buf0 = ls_alloc:cap0;
    ls_bit64 used = 0;
    ls_bit64 chunk = 65536;
    loop (; ; ; ;) {
        or (used + chunk + 1 > cap0) {
            ls_bit64 ncap = cap0 * 2;
            ls_bit64 nb = ls_alloc:ncap;
            ls_bit64 ci = 0;
            loop (; ci < used ; ; ;) {
                ls_bit64 cv = ls_plat_load1:(buf0 + ci);
                ls_plat_store1:(nb + ci), v:cv;
                ci = ci + 1;
            };
            buf0 = nb;
            cap0 = ncap;
        };
        ls_bit64_symbol rn = ls_plat_read:0, buf:(buf0 + used), n:chunk;
        or (rn < 0) { return 0; };
        or (rn == 0) { loopStop; };
        used = used + rn;
    };
    ls_plat_store1:(buf0 + used), v:0;
    or (out_len_p != 0) {
        ls_plat_store64:out_len_p, v:used;
    };
    return buf0;
}

// 路径是否以某后缀结尾（suffix 是 NUL 结尾字面量）
open ls_bit64 as_hsuffix:(ls_bit64)path,(ls_bit8 *)sfx{
    ls_bit64 sfv = sfx;
    ls_bit64 pn = ls_plat_strlen:path;
    ls_bit64 sn = ls_plat_strlen:sfv;
    or (pn < sn){ return 0; };
    ls_bit64 i = 0;
    loop (; i < sn ; ; ;) {
        ls_bit64 a = ls_plat_load1:(path + pn - sn + i);
        ls_bit64 b = ls_plat_load1:(sfv + i);
        or (a != b){ return 0; };
        i = i + 1;
    };
    return 1;
}

// lsa_run：主流程
open ls_bit64 lsa_run:(ls_bit64)argc,argv:(ls_bit64)argv{
    // ★ 2026-12-19（P1 配套）：arena 显式初始化 16MB。
    //   不初始化时靠 ar_alloc 的 lazy init，而基础库 ar_layer_init_size
    //   有个覆盖 bug（r=AR_INIT_T 后被 r=AR_INIT_S 盖掉）→ TRANSIENT 只有 1MB。
    //   1MB 的初始块 → 读 >1MB JSON 时 cap=fsz+1 的 alloc 就得扩 chunk，走到扩 chunk 路径会崩。
    // ★ 2026-12-21：16MB → 64MB（与 parser/sema/codegen 入口一致）。16MB 时汇编
    //   4MB 的 .s（如编译器自身产物）会在 ls_plat_load1 处 SIGSEGV。
    ls_arena_init:67108864;
    or (argc < 2){
        return las_usage:;
    };
    // 解析 argv：in=argv[1]，-o 后为 out
    ls_bit64 inpath = ls_plat_load64:(argv + 8);
    ls_bit64 is_stdin = as_streq:inpath,"-";
    ls_bit64 outpath = 0;
    ls_bit64 i = 2;
    loop (; i < argc ; ; ;) {
        ls_bit64 ap = ls_plat_load64:(argv + i * 8);
        ls_bit64 isO = as_streq:ap,"-o";
        or (isO == 1){
            ls_bit64 j = i + 1;
            or (j < argc){
                outpath = ls_plat_load64:(argv + j * 8);
                i = j;
            };
        };
        i = i + 1;
    };
    or (outpath == 0){
        return las_usage:;
    };
    // 读输入
    ls_bit64 jp = 0;
    ls_bit64 in_len = 0;
    or (is_stdin == 1){
        ls_bit64 lp = ls_alloc:8;
        jp = las_load_stdin:lp;
        in_len = ls_plat_load64:lp;
    } or (1) {
        jp = las_load:inpath;
    };
    or (jp == 0){
        as_write:2,s:"LSA: cannot read input\n";
        return LSA_EXIT_IO;
    };
    // ★ 2026-12-23（定案 H）：.ls 分支已删除 —— LSA 不再自持 .ls 前端。
    //   按后缀分流：.s 文本（编译器 codegen 产物）→ as_stext 逐行解码；其余按 JSON 解码
    ls_bit64 islsa = as_hsuffix:inpath,".lsa";
    or (is_stdin == 1) { islsa = 1; };
    or (islsa == 1){
        ls_bit64 llen = ls_plat_strlen:jp;
        or (is_stdin == 1) { llen = in_len; };
        asm_err_reset:;
        ls_bit64 lrc = as_lsa_compile:jp,srclen:llen;
        or (lrc != 0){
            return LSA_EXIT_DECODE;
        };
    } or (1) {
    ls_bit64 iss = as_hsuffix:inpath,".s";
    or (iss == 1){
        ls_bit64 slen2 = ls_plat_strlen:jp;
        asm_err_reset:;
        asm_setup:;
        ls_bit64 src_rc = as_stext_run:jp,len:slen2;
        or (src_rc != 0){
            return LSA_EXIT_DECODE;
        };
    } or (1) {
        // 解码 + 编码
        js_set_jp:jp;
        asm_err_reset:;
        decode_program:;
    };
    };
    // ★ 2026-12-17（S6/T2）：解码期有错误（未识别助记符/伪指令等）→ 不写 .o，退出码 4
    ls_bit64 en = asm_err_n:;
    or (en > 0){
        as_write:2,s:"LSA: 解码失败，未产出 .o\n";
        return LSA_EXIT_DECODE;
    };
    asm_finish:;
    // 写 Mach-O
    ls_bit64 total = macho_write:;
    ls_bit64 mbuf = mo_buf_g:;
    // O_WRONLY|O_CREAT|O_TRUNC = 1|0x200|0x400 = 0x601；mode 0600
    ls_bit64_symbol ofd = ls_plat_open:outpath,flags:0x601,mode:384;   // 384=0600
    or (ofd < 0){
        as_write:2,s:"LSA: cannot write output\n";
        return LSA_EXIT_IO;
    };
    ls_plat_write:ofd,buf:mbuf,n:total;
    ls_plat_close:ofd;
    return LSA_EXIT_OK;
}
