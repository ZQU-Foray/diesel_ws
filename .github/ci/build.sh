#!/usr/bin/env bash
# CI 构建包装：把「因为缺依赖而跳过某个包」变成一眼可见的**非通过**。
#
#   .github/ci/build.sh
#
# 为什么需要：scripts/colcon_build.sh 在 src/ 下没有 ROS 包时会
# `echo 跳过; exit 0`——这对开发机是对的（零业务代码的元仓本来就该直接过），
# 但在集成 CI 里它会让「一行都没编译」显示成绿色。所以 CI 这条路：
#   1. 先断言 import 之后确实有包，否则 exit 1；
#   2. 调 colcon_build.sh；
#   3. 再比对「磁盘上的包」与「实际构建的包」，差额写进 ::warning
#      和 GITHUB_STEP_SUMMARY，作业摘要里能看到「13/14 通过，1 个未构建」。
#
# 唯一允许的「跳过」是 diesel_vision_frontend：
#   它 CMakeLists.txt 里 find_path(onnxruntime_cxx_api.h) + find_library(onnxruntime)
#   缺一即 message(FATAL_ERROR)，不是可选项。而 pip 的 onnxruntime wheel 不带 C++
#   头文件（1.16.3 / 1.18.1 / 1.19.2 / 1.22.0 / 1.23.2 都实测过），/usr/include 也
#   没有 onnxruntime_cxx_api.h（Ubuntu 22.04 的 apt 里没有这个包）。因此 CI 显式
#   --packages-skip，并打印「未构建 = 非通过」，不装作它过了。
#   TODO(集成 CI)：ONNX Runtime 的 C++ 头文件/库的确切来源确定后（官方预编译包或
#   自建 CI 镜像前缀），去掉下面的 DIESEL_SKIP_PACKAGES 并删掉这一段。
set -euo pipefail

DIESEL_WS_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$DIESEL_WS_ROOT"

# --list-expected：打印「磁盘上有、且没有被 DIESEL_SKIP_PACKAGES 排除」的包名。
# 供工作流的「复核构建产出」步骤复用同一份清单，避免两边各写一遍推导逻辑。
if [[ "${1:-}" == "--list-expected" ]]; then
    colcon list --base-paths src --names-only 2>/dev/null | sort |
        grep -vxF -f <(printf '%s\n' ${DIESEL_SKIP_PACKAGES:-diesel_vision_frontend} |
                     grep -v '^$') || true
    exit 0
fi

# ROS 的 setup.bash 会读 AMENT_TRACE_SETUP_FILES 等未定义变量，与本脚本的
# `set -u` 冲突；只在 source 期间放开 nounset。
set +u
# shellcheck source=/dev/null
source /opt/ros/humble/setup.bash
set -u

all_packages=$(colcon list --base-paths src --names-only 2>/dev/null | sort)
if [[ -z "$all_packages" ]]; then
    echo "错误：src/ 下没有可构建的 colcon 包。集成 CI 不应在这里通过。" >&2
    exit 1
fi

export DIESEL_SKIP_PACKAGES="${DIESEL_SKIP_PACKAGES:-diesel_vision_frontend}"
echo "== 预期构建包数：$(echo "$all_packages" | wc -l)"

# scripts/env.sh 用 `$HOME` 拼 SDK 前缀；容器里 HOME 可能未导出，先兜底。
export HOME="${HOME:-/root}"

# colcon_build.sh 自己也 source ROS 与 env.sh；同样给它的 set -euo pipefail 放行 nounset。
(
    set +u
    bash scripts/colcon_build.sh
)

built=$(echo "$all_packages" | comm -23 - <(printf '%s\n' $DIESEL_SKIP_PACKAGES | sort))
skipped=$(echo "$all_packages" | comm -12 - <(printf '%s\n' $DIESEL_SKIP_PACKAGES | sort))

echo "== 实际构建通过：$(echo "$built" | grep -c . || true) 个包"
if [[ -n "$skipped" ]]; then
    echo "::warning title=有包未构建（非通过）::未构建：$(echo "$skipped" | tr '\n' ' ')" >&2
    if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
        {
            echo "### 集成构建：有包未构建（非通过）"
            echo
            echo "以下 $(echo "$skipped" | grep -c . || true) 个包**未构建**，不视为通过："
            echo
            echo '```'
            echo "$skipped"
            echo '```'
            echo
            echo "原因：\`diesel_vision_frontend/CMakeLists.txt\` 硬依赖 ONNX Runtime C++ 头文件"
            echo "（\`onnxruntime_cxx_api.h\`）+ 库；pip 的 \`onnxruntime\` wheel 只带运行时库、"
            echo "不带头文件，CI 镜像里没有别的来源。见 \`.github/ci/build.sh\` 的 TODO。"
        } >> "$GITHUB_STEP_SUMMARY"
    fi
fi
