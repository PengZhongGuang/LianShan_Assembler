module rqh;
import ls_platform;
import lexer;
open ls_bit64 main:(ls_bit64)argc,argv:(ls_bit64)argv{
    ls_arena_init:67108864;
    ls_bit64 h = 14695981039346656037;
    h = h ^ 65;
    h = h * 1099511628211;
    ls_plat_write:2, buf:"H", n:1;
    return 0;
}
