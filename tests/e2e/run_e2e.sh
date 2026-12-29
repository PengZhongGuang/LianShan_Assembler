#!/usr/bin/env bash
# LSA 端到端测试
# 覆盖：usage 退出码、IO 错误、真实 JSON → Mach-O .o → 链接 → 运行验证。
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT="$(pwd)"
LSA="$ROOT/LSA"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

PASS=0; FAIL=0
pass() { echo "  ✓ $1"; PASS=$((PASS+1)); }
fail() { echo "  ✗ $1"; FAIL=$((FAIL+1)); }

[ -x "$LSA" ] || { echo "LSA 未构建，先 make"; exit 1; }

# 1. 无参 → usage + rc=2
out="$("$LSA" 2>&1)"; rc=$?
case "$out" in
  usage:*) [ "$rc" -eq 2 ] && pass "no-arg: usage + rc=2" || fail "no-arg rc=$rc want 2";;
  *)       fail "no-arg: got '$out' rc=$rc";;
esac

# 2. 输入文件不存在 → rc=3
"$LSA" "$TMP/nope.json" -o "$TMP/x.o" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 3 ] && pass "missing-input: rc=3" || fail "missing-input rc=$rc want 3"

# 3. 真实 JSON（mov $42,%rax; ret）→ .o 含 _helper 全局符号
cat > "$TMP/h.json" <<'JSON'
{"functions":[{"name":"helper","exported":true,"insts":[
  {"op":"mov","kind":"inst","args":[{"kind":"imm","value":42},{"kind":"reg","name":"RAX"}]},
  {"op":"ret","kind":"inst","args":[]}
]}]}
JSON
"$LSA" "$TMP/h.json" -o "$TMP/h.o" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 0 ] && pass "assemble: rc=0" || fail "assemble rc=$rc want 0"
chmod 644 "$TMP/h.o" 2>/dev/null
if [ -f "$TMP/h.o" ] && nm "$TMP/h.o" 2>/dev/null | grep -q "T _helper"; then
  pass "symbol: T _helper present"
else
  fail "symbol: _helper missing in $TMP/h.o"
fi

# 4. 链接 + 运行：helper() 返回 42
cat > "$TMP/drv.c" <<'C'
extern long helper(void);
int main(void){ return (int)helper(); }
C
if clang -c "$TMP/drv.c" -o "$TMP/drv.o" 2>/dev/null \
   && clang -o "$TMP/prog" "$TMP/drv.o" "$TMP/h.o" 2>/dev/null; then
  "$TMP/prog"; rc=$?
  [ "$rc" -eq 42 ] && pass "run: helper()==42" || fail "run: rc=$rc want 42"
else
  fail "link: program did not link"
fi

# 5. T4 真端到端：编译器产 JSON → LSA → 链 → 跑（不用手写 JSON）
#    连山伪函数 FALSE_FUNC_ASSEMBLER_helper 里写 mov imm + ret；
#    编译器 GCC_ls_bin 产 libls_platform.json → LSA 编 .o → clang 链 → helper()==42
if [ -x "$ROOT/GCC_ls_bin" ]; then
  mkdir -p "$TMP/t4"
  cat > "$TMP/t4/t_auto.ls" <<'LS'
module t_auto;

ls_bit64 FALSE_FUNC_ASSEMBLER_helper:(){
    mov:a:42, b:RAX;
    ret:;
}
LS
  ( cd "$TMP/t4" && "$ROOT/GCC_ls_bin" t_auto.ls --module-dir . -S -o t_auto.s >/dev/null 2>&1 )
  # 2026-12-24：JSON 的 name 去掉 FALSE_FUNC_ASSEMBLER_ 前缀（对齐 .lsa 路线/定案 D）
  #   → 符号 = _<module>_<name> = _t_auto_helper
  cat > "$TMP/t4/drv.c" <<'C'
extern long t_auto_helper(void);
int main(void){ return (int)t_auto_helper(); }
C
  if [ -f "$TMP/t4/libls_platform.json" ]; then
    pass "t4-compile: compiler emitted libls_platform.json"
  else
    fail "t4-compile: no libls_platform.json from compiler"
  fi
  if [ -f "$TMP/t4/libls_platform.json" ] && "$LSA" "$TMP/t4/libls_platform.json" -o "$TMP/t4/t_auto.o" >/dev/null 2>&1; then
    pass "t4-assemble: LSA assembled compiler JSON"
  else
    fail "t4-assemble: LSA failed on compiler JSON"
  fi
  if [ -f "$TMP/t4/t_auto.o" ] && clang -c "$TMP/t4/drv.c" -o "$TMP/t4/drv.o" 2>/dev/null \
     && clang -o "$TMP/t4/prog" "$TMP/t4/drv.o" "$TMP/t4/t_auto.o" 2>/dev/null; then
    "$TMP/t4/prog"; rc=$?
    [ "$rc" -eq 42 ] && pass "t4-run: compiler→LSA→link→run exit=42" || fail "t4-run rc=$rc want 42"
  else
    fail "t4-link: compiler JSON .o did not link"
  fi
else
  fail "t4: GCC_ls_bin missing"
fi

echo "----------------------------------------"
echo "LSA e2e: PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
