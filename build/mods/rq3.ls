module rq3;
import ls_platform;
import lexer;
import as_reg;
import as_enc;
import as_decode;
open ls_bit64 test_ret:(ls_bit64)op,(ls_bit64)slot{
    ls_bit64 kd = ls_plat_load64:op;
    ls_bit64 nm = ls_plat_load64:(op + 16);
    or (kd == 1){
        reg_lookup64:nm;
        or (slot == 0){
            seta_reg:;
            return 0;
        };
        setb_reg:;
        return 0;
    };
    return 0;
}
open ls_bit64 main:(ls_bit64)argc,argv:(ls_bit64)argv{
    ls_arena_init:67108864;
    asm_setup:;
    as_cur_op_set:"movq", l:4;
    clear_ab:;
    clear_ow:;
    ls_bit64 nm = ls_alloc:8;
    ls_plat_store1:(nm+0), v:114;
    ls_plat_store1:(nm+1), v:98;
    ls_plat_store1:(nm+2), v:112;
    ls_plat_store1:(nm+3), v:0;
    ls_bit64 op = ls_alloc:80;
    ls_plat_store64:op, v:1;
    ls_plat_store64:(op+16), v:nm;
    ls_plat_store64:(op+24), v:3;
    ls_bit64 x = lsa_set_operand:op, slot:0;
    ls_bit64 y = test_ret:op, slot:0;
    ls_plat_write:2, buf:"y", n:1;
    ls_plat_write:2, buf:"x=", n:2;
    ls_bit64 bb = ls_alloc:12;
    ls_plat_store1:(bb+0), v:(48+(x+1));
    ls_plat_store1:(bb+1), v:(48+a_kind_g:);
    ls_plat_store1:(bb+2), v:(48+a_reg_g:);
    ls_plat_store1:(bb+3), v:10;
    ls_plat_write:2, buf:bb, n:4;
    return 0;
}
