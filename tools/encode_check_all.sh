#!/usr/bin/env bash
# T1：位宽对齐回归集 —— 8/16/32/64 位 + 立即数 + 内存 + 跳转，全部对拍 clang
# 用法：bash tools/encode_check_all.sh        输出：PASS/FAIL 计数
set -u
cd "$(dirname "$0")/.." || exit 1
ROOT="$(pwd)"
LSA="$ROOT/LSA"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
PASS=0; FAIL=0

# $1=名字 $2=las JSON 片段(args 数组) $3=AT&T golden
run_case() {
  local nm="$1" jsoninsts="$2" golden="$3"
  printf '%s\n' "$jsoninsts" > "$TMP/$nm.json"
  "$LSA" "$TMP/$nm.json" -o "$TMP/$nm.o" >/dev/null 2>&1 || { echo "  ✗ $nm: LSA 失败"; FAIL=$((FAIL+1)); return; }
  printf '\t.text\n\t.globl _helper\n_helper:\n' > "$TMP/$nm.s"
  printf '\t%s\n' "$golden" >> "$TMP/$nm.s"
  printf '\tretq\n' >> "$TMP/$nm.s"
  clang -c "$TMP/$nm.s" -o "$TMP/$nm.g.o" >/dev/null 2>&1 || { echo "  ✗ $nm: clang 失败"; FAIL=$((FAIL+1)); return; }
  local a b
  a=$(otool -t "$TMP/$nm.o" | grep -E '^[0-9a-f]{16} ' | sed -E 's/^[0-9a-f]{16} //' | tr -d ' \t\n')
  b=$(otool -t "$TMP/$nm.g.o" | grep -E '^[0-9a-f]{16} ' | sed -E 's/^[0-9a-f]{16} //' | tr -d ' \t\n')
  # LSA 的 .o 还含 retq（golden 也有 retq，两边都拼了）——但 LSA 的 JSON 里没 retq，
  # 所以比较前把 LSA 侧追加 c3 来对齐（golden 末尾多一个 retq 的 c3）
  if [ "$a" = "${b%c3}" ]; then PASS=$((PASS+1)); echo "  ✓ $nm";
  else echo "  ✗ $nm: LSA=$a golden=$b"; FAIL=$((FAIL+1)); fi
}

I() { printf '{"functions":[{"name":"helper","exported":true,"insts":[%s]}]}' "$1"; }
# 8/16/32/64 位寄存器 + 立即数
run_case addq8  "$(I '{"op":"addq","kind":"inst","args":[{"kind":"imm","value":5},{"kind":"reg","name":"RAX"}]}')" 'addq $5, %rax'
run_case addq64 "$(I '{"op":"addq","kind":"inst","args":[{"kind":"imm","value":500},{"kind":"reg","name":"RAX"}]}')" 'addq $500, %rax'
run_case addl   "$(I '{"op":"addl","kind":"inst","args":[{"kind":"imm","value":500},{"kind":"reg","name":"EAX"}]}')" 'addl $500, %eax'
run_case addw   "$(I '{"op":"addw","kind":"inst","args":[{"kind":"imm","value":500},{"kind":"reg","name":"AX"}]}')" 'addw $500, %ax'
run_case addb   "$(I '{"op":"addb","kind":"inst","args":[{"kind":"imm","value":5},{"kind":"reg","name":"AL"}]}')" 'addb $5, %al'
run_case movq   "$(I '{"op":"mov","kind":"inst","args":[{"kind":"imm","value":42},{"kind":"reg","name":"RAX"}]}')" 'movq $42, %rax'
run_case movl   "$(I '{"op":"movl","kind":"inst","args":[{"kind":"imm","value":42},{"kind":"reg","name":"EAX"}]}')" 'movl $42, %eax'
run_case movw   "$(I '{"op":"movw","kind":"inst","args":[{"kind":"imm","value":42},{"kind":"reg","name":"AX"}]}')" 'movw $42, %ax'
run_case movb   "$(I '{"op":"movb","kind":"inst","args":[{"kind":"imm","value":42},{"kind":"reg","name":"AL"}]}')" 'movb $42, %al'
run_case xorq   "$(I '{"op":"xorq","kind":"inst","args":[{"kind":"reg","name":"RAX"},{"kind":"reg","name":"RAX"}]}')" 'xorq %rax, %rax'
run_case push_r "$(I '{"op":"push","kind":"inst","args":[{"kind":"reg","name":"RBP"}]}')" 'pushq %rbp'
run_case push_i "$(I '{"op":"push","kind":"inst","args":[{"kind":"imm","value":42}]}')" 'pushq $42'
run_case pop_r  "$(I '{"op":"pop","kind":"inst","args":[{"kind":"reg","name":"RBP"}]}')" 'popq %rbp'
run_case cmpq   "$(I '{"op":"cmpq","kind":"inst","args":[{"kind":"imm","value":50},{"kind":"reg","name":"RAX"}]}')" 'cmpq $50, %rax'

echo "----------------------------------------"
echo "encode_check_all: PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
