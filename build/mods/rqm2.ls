module rqm2;
import ls_platform;
import lexer;
import as_reg;
open ls_bit64 main:(ls_bit64)argc,argv:(ls_bit64)argv{
    ls_arena_init:67108864;
    ls_bit64 buf = ls_alloc:32;
    ls_plat_store64:buf, v:0;
    ls_bit64 nm = ls_plat_load64:buf;
    nm = nm + 0;
    nm = ls_alloc:8;
    ls_plat_store1:(nm+0), v:114;
    ls_plat_store1:(nm+1), v:98;
    ls_plat_store1:(nm+2), v:112;
    ls_plat_store1:(nm+3), v:0;
    ls_bit64 eq = reg_eqli:nm, lit:"rbp";
    ls_bit64 r1 = reg_lookup64:nm;
    ls_bit64 ok = reg_last_ok:;
    ls_bit64 num = reg_last_num:;
    ls_bit64 bb = ls_alloc:16;
    ls_plat_store1:(bb+0), v:(48+eq);
    ls_plat_store1:(bb+1), v:(48+ok);
    ls_plat_store1:(bb+2), v:(48+num);
    ls_plat_store1:(bb+3), v:10;
    ls_plat_write:2, buf:"M", n:1;
    ls_plat_write:2, buf:bb, n:4;
    return 0;
}
