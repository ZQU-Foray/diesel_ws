#!/usr/bin/env bash
# CI 专用依赖导入：按 .repos 拉全量，并把「私有仓拉不到」降级为警告。
#
#   .github/ci/import_repos.sh
#
# 为什么单独一份而不改 scripts/import_repos.sh：
#   后者是开发机入口，缺 MVS 就直接 exit 1 让人去配凭据，这是对的；
#   CI 的默认构建走 stub（scripts/colcon_build.sh 把
#   DIESEL_BUILD_DRIVER_LIVOX / DIESEL_BUILD_DRIVER_HIKVISION 都置 OFF），
#   不需要 MVS 头文件。若照开发机的口径，没有凭据的 fork PR 会因为
#   「缺一个构建根本不用的 SDK」变红——红得没有信息量。因此这里：
#     1. third_party/mvs_sdk **未拉取**（目录里没有 .git）只发 warning，不 exit 1；
#        一旦它被拉下来，就和别的 pin 一样受「HEAD≠pin 即漂移、即红」约束；
#        文件型 .git（`git worktree` 的检出）同样算「已拉取」，照常受 pin 校验；
#     2. third_party/livox_sdk2 与 third_party/small_gicp 缺失仍然 exit 1
#        （它们真的参与构建：small_gicp 由 colcon_build.sh 现场编译）；
#     3. `|| true` 只用于区分「哪一项失败」，随后逐项断言，不吞掉失败。
#
# 必须在这里自己断言的三件事（少了就是假绿）：
#   - src/ 下确实出现了 package.xml：`vcs import` 是「检出后 self-checkout」，
#     真正的失败原因要靠它暴露；
#   - 父仓的 submodule 已初始化并落在父仓记录的 pin 上：`vcs import` 只 checkout
#     父仓，pb2025_sentry_nav 的 7 个 submodule（point_lio、livox_ros_driver2 等）
#     不跟进来，colcon 就少了 7 个包而没人报错；
#   - 本仓 .repos 的 19 条 pin 每条都在磁盘上落地（否则把「少拉了」当成了「本来就没有」）。
#
# 凭据（可选）：
#   GH_OWNER（默认 ZQU-Foray）+ GH_TOKEN → 用 extraHeader 给
#   https://github.com/<GH_OWNER>/ 注入 token，只作用于本脚本进程，
#   不落盘、不打印。组织名不能换成用户名：改成 https://<user>@github.com/...
#   时 GitHub 对私有仓会回 404 而不是用 token 认证。
set -euo pipefail

DIESEL_WS_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

# 检出走纯 git（见下方 import_one），不依赖 vcstool；只有最后的
# `vcs export --exact` 诊断输出用得到它，缺了也不影响判定。

if [[ -n "${GH_TOKEN:-}" ]]; then
    # actions/checkout 会把 token 备份进 $RUNNER_TEMP 下的一份 git config，并在每个
    # step 开头用 `http.<server>/.extraHeader=AUTHORIZATION: basic ***` 恢复它。
    # 我们再叠一条 Authorization 头，GitHub 回
    # `remote: Duplicate header: "Authorization"` + HTTP 400——首跑就是这么挂的。
    # 所以先清掉继承来的 extraHeader，再用自己的（清空条目本身是合法的空操作）。
    export GIT_CONFIG_COUNT=3
    export GIT_CONFIG_KEY_0="http.https://github.com/.extraHeader"
    export GIT_CONFIG_VALUE_0=""
    export GIT_CONFIG_KEY_1="http.https://github.com.extraHeader"
    export GIT_CONFIG_VALUE_1=""
    # 这一条覆盖组织下所有仓：GITHUB_TOKEN 只能读本仓，私有仓的 404 由下面的
    # 「缺失」断言暴露，届时提示改用只读 PAT（secret）而不是静默降级。
    printf -v GIT_CRED_HEADER 'AUTHORIZATION: basic %s' \
        "$(printf 'x-access-token:%s' "$GH_TOKEN" | base64 | tr -d '\n')"
    export GIT_CONFIG_KEY_2="http.https://github.com/.extraHeader"
    export GIT_CONFIG_VALUE_2="$GIT_CRED_HEADER"
    echo "已注入 GitHub token（作用域：https://github.com/，已清除 checkout 遗留的 extraHeader）"
else
    echo "未提供 token：私有仓拉取会失败并降级为警告"
fi

cd "$DIESEL_WS_ROOT"

# actions/checkout 会把 token 以 **local** 配置写进工作区仓库的 .git/config：
#   git config --local http.https://github.com/.extraheader AUTHORIZATION: basic ***
# 这条配置对工作区下所有子目录生效（git 沿目录层级向上找 .git/config），
# 于是每个 `git clone` 子进程都会继承它。叠上我们自己的 token 会变成
# `remote: Duplicate header` + HTTP 400（首跑就是这么挂的），叠不上也会让
# clone 行为变得不可预期。这里直接清掉本地条目——clone 不依赖工作区配置，
# 真正的认证由上面的 GIT_CONFIG_* 环境变量（只作用于本脚本及其子进程）提供。
git config --local --unset-all 'http.https://github.com/.extraheader' 2>/dev/null || true
git config --local --unset-all 'http.https://github.com.extraheader' 2>/dev/null || true

# 必须先建出 .repos 里每条 pin 的目标目录，再 import。
# vcstool 0.3.0 的 vcs_base.run_command：`if not os.path.exists(cwd): cwd = None`，
# 而 GitClient.clone 的命令是 `git clone <url> '.'`。当目标目录（如全新的 src/foo）
# 不存在时 cwd 变成 None，clone 就在**进程当前目录（仓库根）**里执行，报
# `destination path '.' already exists and is not an empty directory`。
# 开发机上 src/ 早就存在，所以这条只在干净检出（CI）里暴露。
mkdir -p src third_party
python3 - "$DIESEL_WS_ROOT/.repos" "$DIESEL_WS_ROOT" <<'PY'
import os
import sys

import yaml

with open(sys.argv[1], encoding="utf-8") as handle:
    repos = yaml.safe_load(handle)["repositories"]
for path in repos:
    os.makedirs(os.path.join(sys.argv[2], path), exist_ok=True)
print(f"预建 {len(repos)} 个目标目录")
PY
echo "DIESEL_WS_ROOT=$DIESEL_WS_ROOT"


echo "== vcs import（按 .repos）"
# 用 `vcs import --workers 1` 在 CI 里仍然并发过（进度条 19 个点同时出现），
# 表现为「字典序前 4 条成功、其余全部 destination path '.' already exists」。
# 这是 vcstool 0.3.0 实现的并发缺陷（GitClient.clone 执行 `git clone <url> '.'`，
# 依赖进程当前目录），本地串行能过、CI 复现不出来也无法从外部修。
# 与其继续猜，不如用不依赖 vcstool 的确定性做法：逐条在目标目录里
# `git init` + `remote add` + `fetch <pin>` + `checkout`，一次只跑一条，
# 失败能定位到具体仓，也不会污染仓库根。
# 只做「改 remote + 取 pin + 切到 pin」，不改目录归属；失败由 import_one 收拾。
import_one_checkout() {
    local target="$1" url="$2" version="$3"
    git -C "$target" remote set-url origin "$url" || return 1
    # 先按 pin 取（可能是 tag 或裸 SHA；裸 SHA 需要服务端允许单条 fetch），
    # 取不到再退回拉全部分支——CI 不需要历史，但裸 SHA 不在默认 refspec 里。
    if ! git -C "$target" fetch -q --depth 1 origin "$version" 2>/dev/null; then
        git -C "$target" fetch -q --tags origin '+refs/heads/*:refs/remotes/origin/*' || return 1
    fi
    git -C "$target" checkout -q "$version" 2>/dev/null ||
        git -C "$target" checkout -q FETCH_HEAD
}

import_one() {
    local path="$1" url="$2" version="$3" target="$DIESEL_WS_ROOT/$path"
    local created=0
    mkdir -p "$target"
    # 只在空目录里初始化：重复执行脚本不该误删已有工作区。
    if [[ ! -d "$target/.git" ]]; then
        # 文件型 .git 是 `git worktree add` 出来的检出（.git 指向共享父仓的
        # worktrees/<name>）。它已经是一棵检出：不能当空目录 init，更不能走
        # import_one_checkout——`remote set-url origin` 改的是**共享**父仓的
        # config，`checkout` 会把父仓的工作树切走，毁掉共享同一检出的其他人。
        # 视为「已检出」直接放行；HEAD≠pin 由后面的漂移校验照常判红。
        if [[ -e "$target/.git" ]]; then
            echo "worktree（文件型 .git，已检出，跳过取数）：$path" >&2
            return 0
        fi
        if [[ -n "$(ls -A "$target" 2>/dev/null)" ]]; then
            echo "跳过（非空且不是 git 仓）：$path" >&2
            return 1
        fi
        git -C "$target" init -q || return 1
        if ! git -C "$target" remote add origin "$url"; then
            rm -rf "$target/.git"
            return 1
        fi
        created=1
    fi
    if ! import_one_checkout "$target" "$url" "$version"; then
        # 拉取失败时清掉「本次刚 init 出来的空壳 .git」。否则会留下一个 HEAD
        # 不可解析的仓库，下游的缺失判定（只看 .git 在不在）就认它是「已拉取」，
        # 漂移判定再判它 HEAD≠pin —— 私有仓无凭据这种**预期内**的缺失会被判红，
        # 而「MVS 缺失只警告」的取舍就名存实亡。
        # 只有「目录里没有 .git」才等于「未拉取」，这也正是漂移豁免的唯一条件。
        if ((created)); then
            rm -rf "$target/.git"
        fi
        return 1
    fi
}

failed_pins=()
while IFS=$'\t' read -r path url version; do
    [[ -n "$path" ]] || continue
    printf '  %-34s ' "$path"
    if import_one "$path" "$url" "$version"; then
        printf 'OK (%s)\n' "$(git -C "$DIESEL_WS_ROOT/$path" rev-parse --short HEAD)"
    else
        printf 'FAIL\n'
        failed_pins+=("$path")
        echo "   ↳ $url @ $version" >&2
    fi
done < <(python3 - "$DIESEL_WS_ROOT/.repos" <<'PY'
import sys
import yaml

with open(sys.argv[1], encoding="utf-8") as handle:
    data = yaml.safe_load(handle)
for path, spec in data["repositories"].items():
    print(f"{path}\t{spec['url']}\t{spec['version']}")
PY
)
# 注意不能写 ${#failed_pins[@]:-0}：空数组上那是非法替换，bash 会报
# "错误的替换" 且返回非零。先用 :- 取长度。
echo "逐条导入：${#failed_pins[@]} 条失败"


# ---- 逐条断言 .repos 的 pin 都落地 ----
missing=()
drift=()
while IFS=$'\t' read -r path url version; do
    [[ -n "$path" ]] || continue
    # 断言的是「这一条路径自己的仓在不在」，而不是父目录：.repos 的键是
    # src/foo、third_party/foo 这样的子目录，只有 <目录>/.git 能说明它被拉下来了。
    if [[ ! -e "$path/.git" ]]; then
        missing+=("$path")
        echo "缺失: $path  ($url @ ${version:0:12})" >&2
        continue
    fi
    # 目录在不算数：HEAD 必须就是 .repos 写的那条 pin，否则构建的是另一棵树。
    # 不用 `vcs export --exact` 做这件事——它靠分支上游推断 remote，而这里的检出
    # 是 detached 且未拉全分支，会整批报 "Could not determine remote"，
    # 结果「未导入 19 项」却仍判通过，等于又一次假绿。
    actual="$(git -C "$path" rev-parse HEAD 2>/dev/null || true)"
    if [[ "$actual" != "$version" ]]; then
        echo "漂移: $path  .repos=$version 实际=${actual:-无}" >&2
        drift+=("$path")
    else
        echo "OK: $path  (${actual:0:12})"
    fi
done < <(python3 - "$DIESEL_WS_ROOT/.repos" <<'PY'
import sys
import yaml

with open(sys.argv[1], encoding="utf-8") as handle:
    data = yaml.safe_load(handle)
for path, spec in data["repositories"].items():
    print(f"{path}\t{spec['url']}\t{spec['version']}")
PY
)

# ---- submodule：父仓 checkout 后必须跟到它记录的 pin ----
submodules=0
while IFS= read -r -d '' gitdir; do
    repo="$(dirname "$gitdir")"
    [[ -f "$repo/.gitmodules" ]] || continue
    echo "初始化 submodule：${repo#"$DIESEL_WS_ROOT"/}"
    git -C "$repo" submodule update --init --recursive
    submodules=$((submodules + 1))

    # `git ls-tree -r` 的 submodule 行是 "160000 commit <sha>\t<path>"：
    # 第 2 列是固定字符串 commit，第 3 列才是 SHA。
    # `git -C <父仓> rev-parse <sha>` 不穿越 submodule 的 gitlink，会静默失败，
    # 所以校验必须在各个 submodule 目录里做。-q 在失败时不打印，这里先收集再统一报。
    bad=()
    while read -r _mode _type sub_sha _path; do
        [[ "$_mode" == "160000" ]] || continue
        if ! git -C "$repo/$_path" rev-parse -q --verify "${sub_sha}^{commit}" >/dev/null 2>&1; then
            bad+=("${_path}@${sub_sha}")
        fi
    done < <(git -C "$repo" ls-tree -r HEAD)
    if ((${#bad[@]})); then
        echo "错误：${repo#"$DIESEL_WS_ROOT"/} 的 submodule 未解析到记录的 pin：${bad[*]}" >&2
        exit 1
    fi
done < <(find "$DIESEL_WS_ROOT/src" -maxdepth 3 -name .git -prune -print0)
echo "初始化了 ${submodules} 个带 submodule 的上游仓"

# ---- 构建必需的依赖：缺一个就红 ----
fail=0
if [[ -d "$DIESEL_WS_ROOT/src/third_party/livox_sdk2" ]]; then
    echo "错误：SDK 被导入到 src/，请检查 .repos 的键名与导入根目录" >&2
    fail=1
fi
for required in third_party/livox_sdk2 third_party/small_gicp; do
    if [[ -f "$DIESEL_WS_ROOT/$required/CMakeLists.txt" ]]; then
        echo "OK: $required"
    else
        echo "错误：未找到 $required/CMakeLists.txt" >&2
        fail=1
    fi
done

# ---- 私有仓：缺了只警告 ----
if [[ -f "$DIESEL_WS_ROOT/third_party/mvs_sdk/include/MvCameraControl.h" ]]; then
    echo "OK: third_party/mvs_sdk（私有仓）"
else
    echo "::warning title=MVS SDK 未拉取::third_party/mvs_sdk 缺失（私有仓，需要凭据）。默认 DIESEL_BUILD_DRIVER_HIKVISION=OFF 走 stub，构建不需要它；本作业不会因此变红。" >&2
fi

# 漂移：目录在、但 HEAD 不是 .repos 的 pin。一条都不允许。
if ((${#drift[@]})); then
    for path in "${drift[@]}"; do
        # 这里不再对 MVS 单独豁免：缺失判定用的是 `-e`（文件型 .git 也算已检出），
        # 没有 .git 的路径上面已经进了 missing[]、根本不会进 drift[]。留着
        # 「路径名 + ! -d .git」这种豁免只会让 worktree 的漂移被降级成 warning
        # （.git 是文件时 -d 为假）——正是 t2 实测到的假绿形态。
        echo "错误：$path 的检出与 .repos 的 pin 不一致（已拉取但 HEAD≠pin，属漂移）" >&2
        fail=1
    done
fi

# 除 MVS 外的所有 pin 都必须存在。
for path in "${missing[@]:-}"; do
    [[ -z "$path" || "$path" == "third_party/mvs_sdk" ]] && continue
    echo "错误：.repos 中的 $path 未导入" >&2
    fail=1
done

# 组织私有仓（GITHUB_TOKEN 读不到）必须给出可操作的提示：默认的 GITHUB_TOKEN
# 只能读本仓，几个私有依赖会一起 404，看单条 404 很容易误判成仓名写错。
private_missing=()
for path in "${missing[@]:-}"; do
    [[ -n "$path" ]] && private_missing+=("$path")
done
if ((${#private_missing[@]})); then
    cat >&2 <<'TIP'
::notice title=私有仓读不到::GITHUB_TOKEN 只能访问本仓。若上面「缺失」里包含
  src/diesel_* 之类的组织私有仓，请给本仓配置一个有 repo 只读权限的 fine-grained PAT，
  存为 secret 并在 workflow 里以 GH_TOKEN 传入；否则集成 CI 无法完成「按 .repos 拉全量」。
TIP
fi

if [[ ! -d "$DIESEL_WS_ROOT/src" ]]; then
    echo "错误：$DIESEL_WS_ROOT/src 不存在，统计无意义" >&2
    exit 1
fi
# 严格限定在 src/ 下统计：find . 会把 build/、install/ 或仓库自身的 package.xml
# 也算进来，src/ 为空时也可能报出非零，等于自己制造假绿。
packages=$(find "$DIESEL_WS_ROOT/src" -name package.xml | wc -l)
echo "src/ 下 package.xml 数：${packages}"
if ((packages == 0)); then
    echo "错误：vcs import 之后 src/ 下没有任何 package.xml" >&2
    fail=1
fi

if ((fail != 0)); then
    echo "依赖导入未通过上面列出的检查。" >&2
    exit 1
fi
echo "依赖已导入。"
