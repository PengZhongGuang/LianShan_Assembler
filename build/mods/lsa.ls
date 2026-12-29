module lsa;

// LSA 主程序入口：接收 argc/argv（由 libs/start_host.s 提供），
// 转交 as_main.lsa_run，返回退出码。
import as_main;

extern ls_bit64 ls_exit:(ls_bit64)code;

open ls_bit64 main:(ls_bit64)argc,argv:(ls_bit64)argv{
    ls_bit64 rc = lsa_run:argc,argv:argv;
    ls_exit:rc;
    return 0;
}
