# ============================================================
# 连山汇编器 LSA —— 构建
#   本体：src/lsa.ls （连山源码，import 各模块）
#   链法：main_ls_bin4 -S → clang -c → 自有入口 start_host.s + 两静态库
# ★ 铁律：不依赖、不修改编译器工程的 GCC runtime/*.o，全部用自有静态库 + 自有入口。
# ============================================================
ROOT    := $(CURDIR)
# 用 C 版编译器 GCC_ls_bin_tmp（main_ls_bin4 对「模块级指针全局」编出 lea 取址 bug）
CC      := $(ROOT)/main_ls_bin4
BASE_A  := $(ROOT)/libls_baselib.a
PLAT_A  := $(ROOT)/libls_platform.a
FACADE  := $(ROOT)/libs/ls_platform.ls
HOST_S  := $(ROOT)/libs/start_host.s
LSA     := $(ROOT)/LSA
OUT     := $(ROOT)/build
MODS    := $(OUT)/mods

SRCS := $(wildcard src/*.ls)
MAIN := src/lsa.ls

LDFLAGS := -nostartfiles -Wl,-e,_start -Wl,-stack_size,0x1000000 \
           -Wl,-ld_classic -Wl,-arch,x86_64 -Wl,-platform_version,macos,13.0,13.0

.PHONY: all clean e2e
all: $(LSA)

check-env:
	@test -x "$(CC)"    || { echo "error: 找不到编译器 $(CC)"; exit 1; }
	@test -f "$(BASE_A)"|| { echo "error: 找不到 $(BASE_A)"; exit 1; }
	@test -f "$(PLAT_A)"|| { echo "error: 找不到 $(PLAT_A)"; exit 1; }

$(LSA): check-env $(SRCS) $(HOST_S)
	@mkdir -p "$(MODS)"
	@for f in $(SRCS); do cp -f "$(ROOT)/$$f" "$(MODS)/$$(basename $$f)"; done
	@cp -f "$(FACADE)" "$(MODS)/ls_platform.ls"
	@echo "  LS   $(MAIN) → $@"
	@"$(CC)" "$(MODS)/$(notdir $(MAIN))" --module-dir "$(MODS)" -S -o "$(OUT)/lsa.s"
	@clang -c "$(OUT)/lsa.s" -o "$(OUT)/lsa.o"
	@clang -c "$(HOST_S)" -o "$(OUT)/start_host.o"
	@clang -o "$(LSA)" $(LDFLAGS) \
		"$(OUT)/start_host.o" "$(OUT)/lsa.o" "$(BASE_A)" "$(PLAT_A)" 2>&1 | grep -v "warning" || true
	@test -x "$(LSA)" || { echo "  ❌ 未产出 $(LSA)"; exit 1; }
	@echo "  ✅ $(LSA)"

e2e: $(LSA)
	@bash tests/e2e/run_e2e.sh

clean:
	@rm -rf "$(OUT)" "$(LSA)"
	@echo "  clean"
