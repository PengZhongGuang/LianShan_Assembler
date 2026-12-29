module rr4;
import ls_platform;
import lexer;
import as_reg;
import as_enc;
open ls_bit64 main:(ls_bit64)argc,argv:(ls_bit64)argv{
    ls_arena_init:67108864;
    ls_bit64 nm = ls_alloc:8;
    ls_plat_store1:(nm+0), v:114;
    ls_plat_store1:(nm+1), v:98;
    ls_plat_store1:(nm+2), v:112;
    ls_plat_store1:(nm+3), v:0;
    ls_bit64 rr = reg_lookup64:nm;
    ls_bit64 nv = reg_last_num:;
    ls_bit64 wv = reg_last_w:;
    ls_bit64 cv = reg_last_cls:;
    ls_bit64 xv = reg_last_rex8:;
    ls_bit64 bb = ls_alloc:12;
    ls_plat_store1:(bb+0), v:(48+nv);
    ls_plat_store1:(bb+1), v:(48+wv);
    ls_plat_store1:(bb+2), v:(48+cv);
    ls_plat_store1:(bb+3), v:(48+xv);
    ls_plat_store1:(bb+4), v:10;
    ls_plat_write:2, buf:bb, n:5;
    return 0;
}
