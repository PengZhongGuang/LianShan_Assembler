module rr5;
import ls_platform;
import lexer;
import as_reg;
import as_enc;
import as_decode;
open ls_bit64 main:(ls_bit64)argc,argv:(ls_bit64)argv{
    ls_arena_init:67108864;
    ls_bit64 nm = ls_alloc:8;
    ls_plat_store1:(nm+0), v:114;
    ls_plat_store1:(nm+1), v:98;
    ls_plat_store1:(nm+2), v:112;
    ls_plat_store1:(nm+3), v:0;
    ls_bit64 rr = reg_lookup64:nm;
    ls_bit64 okv = reg_last_ok:;
    ls_plat_write:2, buf:nm, n:3;
    ls_bit64 bb = ls_alloc:12;
    ls_plat_store1:(bb+0), v:32;
    ls_plat_store1:(bb+1), v:(48+okv);
    ls_plat_store1:(bb+2), v:10;
    ls_plat_write:2, buf:bb, n:3;
    asm_setup:;
    as_cur_op_set:"movq", l:4;
    clear_ab:;
    clear_ow:;
    ls_bit64 rr2 = reg_lookup64:nm;
    ls_bit64 okv2 = reg_last_ok:;
    ls_plat_store1:(bb+1), v:(48+okv2);
    ls_plat_write:2, buf:bb, n:3;
    seta_reg:;
    
    
    

    return 0;
}
