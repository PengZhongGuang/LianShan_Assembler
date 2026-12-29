#!/bin/bash
# ============================================================
# LianShan_Assembler / LSA_MAIN.sh
#
#   第一步：GCC_ls_bin 编译汇编器 → LSA_C（工程根目录）
#   第二步：main_ls_bin4 编译汇编器 → LSA（工程根目录）
#   第三步：对比 C 版 / 自举版两套文件是否一致
#           一致 → 第四步；不一致 → 写 LSA_MAIN_TestReport.md 并停
#   第四步：测试 LSA 文件（e2e + encode_check_all + 可运行）
#           通过 → 第五步；失败 → 写 LSA_MAIN_TestReport.md 并停
#   第五步：提交 git
#   第六步：把 LSA 复制到 9 个兄弟工程
#
#   用法：bash LSA_MAIN.sh
#   cd /Users/zihua/Desktop/LianShan_Assembler && bash LSA_MAIN.sh
#   cd /Users/zihua/Desktop/LianShan_Assembler && bash LSA_MAIN.sh --no-git
#
#   启动项目：汇编器
#   汇编器文件目录：`/Users/zihua/Desktop/LianShan_Assembler/*.*`
#   本轮窗口对话全是本目录内容，后边的对话我就不在一一重复。
#   查看测试报告：`/Users/zihua/Desktop/LianShan_Assembler/LSA_MAIN_TestReport.md`
#   根据报告修改bug，无论是否修改完成或碰到越界问题都要汇报给我。你不要测试和越界修改。
#
#
# ============================================================
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT" || exit 1

CC_C="$ROOT/GCC_ls_bin"          # C 版（根编译器）
CC_S="$ROOT/main_ls_bin4"        # 自举版
BASE_A="$ROOT/libls_baselib.a"
PLAT_A="$ROOT/libls_platform.a"
FACADE="$ROOT/libs/ls_platform.ls"
HOST_S="$ROOT/libs/start_host.s"
REPORT="$ROOT/LSA_MAIN_TestReport.md"
WORK="$(mktemp -d /tmp/lsa_main_XXXXXX)"
trap 'rm -rf "$WORK"' EXIT

DO_GIT=1
for a in "$@"; do
    case "$a" in
        --no-git) DO_GIT=0 ;;
        *) echo "未知参数: $a"; exit 2 ;;
    esac
done

STEP=0
say() { echo "[$STEP] $*"; }

write_report() {
    local title="$1"; shift
    {
        echo "# LSA_MAIN_TestReport"
        echo
        echo "- 工程：$ROOT"
        echo "- 时间：$(date '+%Y-%m-%d %H:%M:%S')"
        echo "- 结论：**$title**"
        echo
        echo "## 详情"
        echo '```'
        for ln in "$@"; do echo "$ln"; done
        echo '```'
    } > "$REPORT"
    say "报告已写入 $REPORT"
}

fail() {
    local step="$1"; shift
    say "❌ $step 失败"
    write_report "$step 失败" "$@"
    exit 1
}

# 9 个兄弟工程（第六步复制目标）
DEST_DIRS="/Users/zihua/Desktop/LianShan_Linker
/Users/zihua/Desktop/LianShan_BaseLibrary
/Users/zihua/Desktop/LianShan_Platform
/Users/zihua/Desktop/LianShan_Scripts
/Users/zihua/Desktop/LianShan_SeeProgram
/Users/zihua/Desktop/LianShan_SysKernel
/Users/zihua/Desktop/LianShan_Toolchain
/Users/zihua/Desktop/LianShan_Compiler/bin
/Users/zihua/Desktop/LianShan_self_bootstrap"

# ------------------------------------------------------------
# 铺平源码 + 门面
# ------------------------------------------------------------
prep_moddir() {
    local dir="$1"
    mkdir -p "$dir"
    cp "$ROOT"/src/*.ls "$dir"/
    cp "$FACADE" "$dir"/ls_platform.ls
}

# LSA 链接参数（静态库 + 自有入口，第一铁律：零 GCC runtime .o）
LSA_LDFLAGS="-nostartfiles -Wl,-e,_start -Wl,-stack_size,0x1000000 \
-Wl,-ld_classic -Wl,-arch,x86_64 -Wl,-platform_version,macos,13.0,13.0"

# ------------------------------------------------------------
# 编译一套汇编器：$1=编译器 $2=输出目录 $3=标签
#   产出: $2/lsa.o（汇编目标）
# ------------------------------------------------------------
build_lsa() {
    local CC="$1" WDIR="$2" TAG="$3"
    prep_moddir "$WDIR"
    "$CC" "$WDIR/lsa.ls" --module-dir "$WDIR" -S -o "$WDIR/lsa.s" \
        >"$WDIR/build.log" 2>&1
    [ -s "$WDIR/lsa.s" ] || return 1
    clang -c "$WDIR/lsa.s" -o "$WDIR/lsa.o" >>"$WDIR/build.log" 2>&1 || return 1
    clang -c "$HOST_S" -o "$WDIR/start_host.o" >>"$WDIR/build.log" 2>&1 || return 1
    return 0
}

# 从 .o 生成可执行：$1=WDIR $2=输出可执行名
link_lsa() {
    local WDIR="$1" BIN="$2"
    clang -o "$ROOT/${BIN}" $LSA_LDFLAGS "$WDIR/start_host.o" "$WDIR/lsa.o" \
        "$BASE_A" "$PLAT_A" >>"$WDIR/build.log" 2>&1 || return 1
    return 0
}

# 导出 T 符号（nm，排序去重）
norm_syms() {
    local f="$1"
    if [ -f "$f" ]; then
        nm "$f" 2>/dev/null | awk '$2=="T"{print $3}' | sort -u
    fi
}

# ============================================================
# 第一步：GCC_ls_bin 编译汇编器 → LSA_C
# ============================================================
STEP=1
say "GCC_ls_bin 编译汇编器 ..."
[ -x "$CC_C" ] || fail "第一步" "找不到编译器 $CC_C"
[ -f "$BASE_A" ] || fail "第一步" "找不到 $BASE_A"
[ -f "$PLAT_A" ] || fail "第一步" "找不到 $PLAT_A"
[ -f "$FACADE" ] || fail "第一步" "找不到门面 $FACADE"

W_C="$WORK/c"
build_lsa "$CC_C" "$W_C" "C" || fail "第一步（C 版编译）" "$(tail -20 "$W_C/build.log" 2>/dev/null)"
link_lsa "$W_C" "LSA_C" || fail "第一步（C 版链接）" "$(tail -10 "$W_C/build.log" 2>/dev/null)"
[ -x "$ROOT/LSA_C" ] || fail "第一步" "未产出 LSA_C"
say "✅ LSA_C 产出完毕"

# ============================================================
# 第二步：main_ls_bin4 编译汇编器 → LSA
# ============================================================
STEP=2
say "main_ls_bin4 编译汇编器 ..."
[ -x "$CC_S" ] || fail "第二步" "找不到编译器 $CC_S"

W_S="$WORK/s"
build_lsa "$CC_S" "$W_S" "" || fail "第二步（自举版编译）" "$(tail -10 "$W_S/build.log" 2>/dev/null)"
link_lsa "$W_S" "LSA" || fail "第二步（自举版链接）" "$(tail -10 "$W_S/build.log" 2>/dev/null)"
[ -x "$ROOT/LSA" ] || fail "第二步" "未产出 LSA"
say "✅ LSA 产出完毕"

# ============================================================
# 第三步：对比 C 版 / 自举版 两套文件是否一致
# ============================================================
STEP=3
say "对比 C 版 / 自举版 ..."
DIFF_TXT="$WORK/step3_diff.txt"
: > "$DIFF_TXT"

# 3.1 导出 T 符号对比
norm_syms "$ROOT/LSA_C" > "$WORK/c.syms"
norm_syms "$ROOT/LSA"   > "$WORK/s.syms"

# 关键符号探针
KEY_SYMS="_main _as_main_lsa_run _as_decode_asm_err _as_enc_enc_push_r"

{
    echo "== 3.1 导出 T 符号对比（nm）=="
    echo "LSA_C : $(wc -l < "$WORK/c.syms" | tr -d ' ') 个"
    echo "LSA   : $(wc -l < "$WORK/s.syms" | tr -d ' ') 个"
    echo
    echo "-- 符号差异（< C 独有 / > 自举独有） --"
    diff "$WORK/c.syms" "$WORK/s.syms" | sed 's/^</  < C 独有:/; s/^>/  > 自举独有:/'
    echo
    echo "== 3.2 关键符号探针（两边都在）=="
    for s in $KEY_SYMS; do
        printf "  %-28s C=%s S=%s\n" "$s" \
            "$(grep -qx "$s" "$WORK/c.syms" && echo Y || echo N)" \
            "$(grep -qx "$s" "$WORK/s.syms" && echo Y || echo N)"
    done
    echo
    echo "== 3.3 文件大小 / sha256 =="
    ls -l "$ROOT/LSA_C" "$ROOT/LSA" 2>/dev/null
    shasum -a 256 "$ROOT/LSA_C" "$ROOT/LSA" 2>/dev/null
} >> "$DIFF_TXT" 2>&1

SAME=1
if ! cmp -s "$WORK/c.syms" "$WORK/s.syms"; then SAME=0; fi
# 关键符号必须两边都有
for s in $KEY_SYMS; do
    grep -qx "$s" "$WORK/c.syms" || SAME=0
    grep -qx "$s" "$WORK/s.syms" || SAME=0
done

if [ "$SAME" != "1" ]; then
    {
        echo
        echo "== 结论 =="
        echo "C 版 / 自举版导出的 T 符号集合不一致，停止（不进入第四步）。"
    } >> "$DIFF_TXT"
    fail "第三步（C 版 / 自举版不一致）" "$(cat "$DIFF_TXT")"
fi

say "✅ 两套导出符号集合一致（LSA_C 对 LSA）"

# ============================================================
# 第四步：测试 LSA 文件
# ============================================================
STEP=4
say "测试 LSA 文件 ..."
TLOG="$WORK/step4.log"
TEST_OK=1

# --- 4.1 LSA 可运行（无参数时吐 usage）---
say "  4.1 LSA 可运行检查 ..."
if [ -x "$ROOT/LSA" ]; then
    "$ROOT/LSA" > "$WORK/lsa_usage.txt" 2>&1
    rc=$?
    if ! grep -q "usage: LSA" "$WORK/lsa_usage.txt"; then
        echo "❌ LSA 运行异常（rc=${rc}）" >> "$TLOG"
        cat "$WORK/lsa_usage.txt" >> "$TLOG"
        TEST_OK=0
    else
        echo "✅ LSA usage 正常（rc=${rc}）" >> "$TLOG"
    fi
else
    echo "❌ 找不到 LSA" >> "$TLOG"; TEST_OK=0
fi

# --- 4.2 e2e 测试 ---
say "  4.2 e2e 测试 ..."
if [ -f "$ROOT/tests/e2e/run_e2e.sh" ]; then
    bash "$ROOT/tests/e2e/run_e2e.sh" >> "$TLOG" 2>&1 || TEST_OK=0
else
    echo "❌ 找不到 tests/e2e/run_e2e.sh" >> "$TLOG"; TEST_OK=0
fi

# --- 4.3 位宽回归集 encode_check_all ---
say "  4.3 encode_check_all 测试 ..."
if [ -f "$ROOT/tools/encode_check_all.sh" ] && [ "$TEST_OK" = "1" ]; then
    bash "$ROOT/tools/encode_check_all.sh" >> "$TLOG" 2>&1 || TEST_OK=0
fi

if [ "$TEST_OK" != "1" ]; then
    fail "第四步（LSA 测试未通过）" "$(cat "$TLOG")"
fi

say "✅ LSA 测试通过（usage + e2e + encode_check_all）"

# ============================================================
# 第五步：提交 git
# ============================================================
STEP=5
say "提交 git ..."
if [ "$DO_GIT" != 1 ]; then
    say "   --no-git：跳过提交"
else
    GIT_LOG="$WORK/step5.log"
    {
        git -C "$ROOT" add -A
        if git -C "$ROOT" diff --cached --quiet; then
            echo "工作区无改动，无需提交"
        else
            git -C "$ROOT" commit -m "chore(LSA): LSA_MAIN.sh 产出并同步 LSA 主文件" 2>&1
            git -C "$ROOT" log --oneline -1 2>&1
        fi
    } > "$GIT_LOG" 2>&1
    cat "$GIT_LOG"
    say "✅ git 已处理"
fi

# ============================================================
# 第六步：复制 LSA 到 9 个兄弟工程
# ============================================================
STEP=6
say "复制 LSA 到 9 个兄弟工程 ..."
for d in $DEST_DIRS; do
    if [ -d "$d" ]; then
        cp -f "$ROOT/LSA" "$d/LSA" \
            && echo "  ✅ $d/LSA" || echo "  ❌ $d/LSA（复制失败）"
    else
        echo "  ⚠️ 目录不存在，跳过: $d"
    fi
done

echo
echo "🎉 全部完成（第一步 → 第六步）"
exit 0
