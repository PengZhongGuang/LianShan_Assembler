module rr2;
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
    ls_plat_write:2, buf:nm, n:4;
    return rr;
}
