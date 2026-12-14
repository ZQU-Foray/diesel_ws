#!/usr/bin/env bash
# CI 构建包装：把「没编」与「编过」彻底分开，任何「少编了」都不允许是绿色。
#
#   .github/ci/build.sh                 # 正式构建
#   .github/ci/build.sh --list-expected # 只打印应构建的包名（供产出复核复用）
#
# 为什么需要：scripts/colcon_build.sh 在 src/ 下没有 ROS 包时会
# `echo 跳过; exit 0`——这对开发机是对的（零业务代码的元仓本来就该直接过），
# 但在集成 CI 里它会让「一行都没编译」显示成绿色。所以 CI 这条路：
#   1. 先枚举包；src/ 缺失、colcon 枚举失败、或一个包都没有，一律 exit 1
#      （「零个包」不是「零个失败」，空集必须失败）；
#   2. 调 colcon_build.sh；
#   3. 比对「磁盘上的包」与「应构建的包」，有差额就写 step summary，
#      并且**让作业失败**：跳过 ≠ 通过，摘要只是让差额可读，不替代红灯。
#
# 唯一允许的「跳过」是 diesel_vision_frontend：
#   它 CMakeLists.txt 里 find_path(onnxruntime_cxx_api.h) + find_library(onnxruntime)
#   缺一即 message(FATAL_ERROR)，不是可选项。而 pip 的 onnxruntime wheel 不带 C++
#   头文件（1.16.3 / 1.18.1 / 1.19.2 / 1.22.0 / 1.23.2 都实测过），/usr/include 也
#   没有 onnxruntime_cxx_api.h（Ubuntu 22.04 的 apt 里没有这个包）。因此 CI 显式
#   --packages-skip，把它列进摘要，并因此**判本作业失败**——「编不了」要红，
#   不能只写在摘要里。
#   TODO(集成 CI)：ONNX Runtime 的 C++ 头文件/库的确切来源确定后（官方预编译包或
#   自建 CI 镜像前缀），去掉下面的 DIESEL_SKIP_PACKAGES 并删掉这一段；
#   在此之前该作业预期为红。
set -euo pipefail

DIESEL_WS_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$DIESEL_WS_ROOT"

# 与 scripts/colcon_build.sh 共用同一个变量，外部可覆盖。
SKIP_PACKAGES="${DIESEL_SKIP_PACKAGES:-diesel_vision_frontend}"

# ROS 的 setup.bash 会读 AMENT_TRACE_SETUP_FILES 等未定义变量，与本脚本的
# `set -u` 冲突；只在 source 期间放开 nounset。
# 放在 --list-expected 分支之前：枚举包同样要在 ROS 环境里做，不能拿一个
# 「ROS 还没 source、colcon 没跑起来」的空清单当成功（那正是上一轮的假绿路径）。
set +u
# shellcheck source=/dev/null
source /opt/ros/humble/setup.bash
set -u

# 枚举 src/ 下的包。三条硬约束（缺一条就是假绿）：
#   - 不吞 stderr、不加 `|| true`：colcon 枚举失败必须让调用方看见；
#   - src/ 不存在 / 枚举失败 / 零个包，一律失败；
#   - --list-expected 与正式构建共用这一份推导，避免两边各写一遍、慢慢走偏。
list_packages() {
    local packages
    if [[ ! -d src ]]; then
        echo "错误：src/ 不存在，无法枚举包。集成 CI 不应在这里通过。" >&2
        return 1
    fi
    if ! packages="$(colcon list --base-paths src --names-only | sort)"; then
        echo "错误：colcon list 执行失败，无法枚举 src/ 下的包。" >&2
        return 1
    fi
    if [[ -z "$packages" ]]; then
        echo "错误：src/ 下没有可构建的 colcon 包。集成 CI 不应在这里通过。" >&2
        return 1
    fi
    printf '%s\n' "$packages"
}

all_packages="$(list_packages)" || exit 1

# 跳过名单按空格拆分（与 colcon_build.sh 的 --packages-skip 一致）。
# shellcheck disable=SC2086
to_build="$(printf '%s\n' "$all_packages" |
    grep -vxF -f <(printf '%s\n' $SKIP_PACKAGES | grep -v '^$') || true)"
# shellcheck disable=SC2086
skipped="$(printf '%s\n' "$all_packages" |
    grep -xF -f <(printf '%s\n' $SKIP_PACKAGES | grep -v '^$') || true)"
if [[ -z "$to_build" ]]; then
    echo "错误：DIESEL_SKIP_PACKAGES 把全部包都排除了，没有包会真正构建。" >&2
    echo "集成 CI 不应在这里通过。" >&2
    exit 1
fi

# --list-expected：打印「磁盘上有、且没有被 SKIP 排除」的包名，供工作流的
# 「复核构建产出」步骤复用同一份清单。空清单已在上面判失败，不会以 0 行通关。
if [[ "${1:-}" == "--list-expected" ]]; then
    printf '%s\n' "$to_build"
    exit 0
fi

export DIESEL_SKIP_PACKAGES="$SKIP_PACKAGES"
echo "== src/ 下包数：$(printf '%s\n' "$all_packages" | wc -l)"
echo "== 应构建包数：$(printf '%s\n' "$to_build" | wc -l)"

# scripts/env.sh 用 `$HOME` 拼 SDK 前缀；容器里 HOME 可能未导出，先兜底。
export HOME="${HOME:-/root}"

# colcon_build.sh 自己也 source ROS 与 env.sh；同样给它的 set -euo pipefail 放行 nounset。
(
    set +u
    bash scripts/colcon_build.sh
)

# colcon_build.sh 以 set -e 收尾：它 exit 0 即没有包编失败。所以「应构建集」
# 同时就是「本次真正编过的集」。但报告里仍按推导口径写（不写成「实际构建通过」），
# 免得把一份集合减法当成构建证据。
echo "== 本次应构建的包均返回成功：$(printf '%s\n' "$to_build" | wc -l) 个"

if [[ -n "$skipped" ]]; then
    skipped_count=$(printf '%s\n' "$skipped" | wc -l)
    echo "::error title=有包未构建（判为失败）::未构建：$(printf '%s\n' "$skipped" | tr '\n' ' ')"
    if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
        {
            echo "### 集成构建：有包未构建（作业判失败）"
            echo
            echo "以下 ${skipped_count} 个包**未构建**，不视为通过："
            echo
            echo '```'
            echo "$skipped"
            echo '```'
            echo
            echo "原因：\`diesel_vision_frontend/CMakeLists.txt\` 硬依赖 ONNX Runtime C++ 头文件"
            echo "（\`onnxruntime_cxx_api.h\`）+ 库；pip 的 \`onnxruntime\` wheel 只带运行时库、"
            echo "不带头文件，CI 镜像里没有别的来源。见 \`.github/ci/build.sh\` 的 TODO。"
            echo
            echo "口径：**跳过 ≠ 通过**。还有包没编，本作业就是失败；"
            echo "直到 CI 镜像预置 ONNX Runtime（或前端改为无 ONNX 时降级 stub）为止。"
        } >> "$GITHUB_STEP_SUMMARY"
    fi
    echo "错误：有 ${skipped_count} 个包未构建，作业按失败处理（跳过 ≠ 通过）。" >&2
    exit 1
fi
echo "== 全部 $(printf '%s\n' "$to_build" | wc -l) 个应构建包均已构建"
