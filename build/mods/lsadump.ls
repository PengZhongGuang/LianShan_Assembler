module lsadump;
import ls_platform;
import lexer;
import parser;
import ast_def;
import as_lower;
open ls_bit64 main:(ls_bit64)argc,argv:(ls_bit64)argv{
    ls_bit64 src = "module foo;\nopen ls_bit64 main:(){\n    pushq:a:RBP;\n    movq:a:42, b:RAX;\n    ret:;\n}\n";
    ls_bit64 sl = ls_plat_strlen:src;
    Parser *p = parser_new:src,src_len:sl,init_cap:256;
    parser_tokenize:p;
    parser_set_lsa_mode:1;
    ls_bit64 mid = parse_module:p;
    ls_bit64 nf = ast_child_count:p,id:mid;
    ls_bit64 fi = 0;
    loop (; fi < nf ; ; ;) {
        ls_bit64 fn = ast_child:p,id:mid,i:fi;
        ls_bit64 fk = get_ast_kind:p,id:fn;
        or (fk == AST_FUNC_DECL){
            ls_bit64 ob = ls_alloc:16;
            as_lower_block:p,ast_id:fn,out_buf:ob;
            ls_bit64 prog = ls_plat_load64:ob;
            ls_bit64 cnt = ls_plat_load64:(ob + 8);
            ls_plat_write:2, buf:"cnt=", n:4;
            ls_digit:cnt; ls_plat_write:2, buf:" ", n:1;
            ls_bit64 i = 0;
            loop (; i < cnt ; i = i + 1 ;0;) {
                ls_bit64 ins = prog + i * 368;
                ls_plat_write:2, buf:"[", n:1;
                ls_bit64 npd = ls_plat_load64:(ins+8);
                ls_plat_write:2, buf:npd, n:3;
                ls_plat_write:2, buf:" kind=", n:6;
                ls_bit64 kdd = ls_plat_load64:ins;
                ls_digit:kdd;
                ls_plat_write:2, buf:" na=", n:4;
                ls_bit64 nad = ls_plat_load64:(ins+24);
                ls_digit:nad;
                ls_bit64 kk = 0;
                loop (; kk < nad ; kk = kk + 1 ;0;) {
                    ls_bit64 opa = ins + (6 + kk * 10) * 8;
                    ls_plat_write:2, buf:"{k=", n:3;
                    ls_bit64 okd = ls_plat_load64:opa;
                    ls_digit:okd;
                    ls_plat_write:2, buf:" ", n:1;
                };
                ls_plat_write:2, buf:"] ", n:2;
            };
        };
        fi = fi + 1;
    };
    ls_plat_write:2, buf:"\n", n:1;
    return 0;
}
open ls_bit64 ls_digit:(ls_bit64)v0{
    ls_bit64 v = v0;
    or (v == 0){ ls_plat_write:2, buf:"0", n:1; return 0; };
    ls_bit64 tb = ls_alloc:32;
    ls_bit64 n = 0;
    loop (; v > 0 ; ; ;) {
        ls_bit64 dd = v % 10;
        ls_bit64 dv = 48 + dd;
        ls_plat_store1:(tb + n), v:dv;
        n = n + 1;
        v = v / 10;
    };
    ls_bit64 rv = ls_alloc:32;
    ls_bit64 i = 0;
    loop (; i < n ; ; ;) {
        ls_bit64 idx = n - 1 - i;
        ls_bit64 cv = ls_plat_load1:(tb + idx);
        ls_plat_store1:(rv + i), v:cv;
        i = i + 1;
    };
    ls_plat_write:2, buf:rv, n:n;
    return 0;
}
