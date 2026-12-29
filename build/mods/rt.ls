module rt;
import ls_platform;
import as_reg;
import lexer;
open ls_bit64 main:(ls_bit64)argc,argv:(ls_bit64)argv{
    // no init
    ls_bit64 nm = ls_alloc:8;
    ls_plat_store1:(nm+0), v:82;
    ls_plat_store1:(nm+1), v:65;
    ls_plat_store1:(nm+2), v:88;
    ls_plat_store1:(nm+3), v:0;
    ls_bit64 rr = reg_lookup64:nm;
    ls_bit64 okv = reg_last_ok:;
    ls_bit64 numv = reg_last_num:;
    ls_bit64 wv = reg_last_w:;
    ls_bit64 c0 = 48 + okv;
    ls_bit64 c1 = 48 + numv;
    ls_bit64 c2 = 48 + wv;
    ls_plat_store1:(nm+0), v:c0;
    ls_plat_store1:(nm+1), v:c1;
    ls_plat_store1:(nm+2), v:c2;
    ls_plat_write:2, buf:nm, n:4;
    ls_plat_write:2, buf:"\n", n:1;
    ls_bit64 e1 = reg_eqli:nm, lit:"rax";
    return e1;
}
