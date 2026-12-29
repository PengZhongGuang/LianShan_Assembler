module rq2;
import ls_platform;
import lexer;
open ls_bit64 f:(ls_bit64)op{
    ls_bit64 *o[] = op;
    ls_bit64 a = o[0];

    ls_plat_write:2, buf:"a=", n:2;
    ls_bit64 bb = ls_alloc:8;
    ls_plat_store1:(bb+0), v:(48+a);
    ls_plat_write:2, buf:bb, n:1;
    return 0;
}
open ls_bit64 main:(ls_bit64)argc,argv:(ls_bit64)argv{
    ls_arena_init:67108864;
    return f:7;
}
