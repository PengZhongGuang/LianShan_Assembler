module rr3;
import ls_platform;
import lexer;
import as_reg;
open ls_bit64 main:(ls_bit64)argc,argv:(ls_bit64)argv{
    ls_arena_init:67108864;
    ls_bit64 nm = ls_alloc:8;
    ls_plat_store1:(nm+0), v:82;
    ls_plat_store1:(nm+1), v:65;
    ls_plat_store1:(nm+2), v:88;
    ls_plat_store1:(nm+3), v:0;
    ls_bit64 rr = reg_lookup64:nm;
    ls_bit64 okv = reg_last_ok:;
    ls_bit64 numv = reg_last_num:;
    ls_bit64 wv = reg_last_w:;
    ls_bit64 bb = ls_alloc:8;
    ls_plat_store1:(bb+0), v:(48+okv);
    ls_plat_store1:(bb+1), v:(48+numv);
    ls_plat_store1:(bb+2), v:(48+wv);
    ls_plat_write:2, buf:bb, n:3;
    ls_plat_write:2, buf:" ", n:1;
    ls_bit64 e1 = reg_eqli:nm, lit:"rax";
    ls_bit64 bb2 = ls_alloc:8;
    ls_plat_store1:(bb2+0), v:(48+e1);
    ls_plat_write:2, buf:bb2, n:1;
    return rr;
}
