# 关键工程决策日志

> 记录 fork patch、换版本、**破坏性接口变更**、架构取舍。
> 格式见 `foray_docs/repository_structure.md` §7.2。

---

## Decision

Date: 2026-02-19

Context: 本仓从 0 初始化。需要确定它在整体架构中的位置与依赖边界。

Decision: 本仓定位为 **META** 层，owner 角色为「架构」，
依赖层级 无。

Reason:
- 切分判据 C1–C6 见 `foray_docs/repository_structure.md` §1
- 粒度结论：**一个仓 = 一个团队角色 + 一个变更率档位**
- **零业务代码。** 整机 tag = 可复现的「那一台能跑的车」

Alternatives:
- 并入相邻仓（减少仓库数量，但违反团队边界或变更率差异）

Rejected:
- 按 ROS 2 package 粒度切仓 —— 会导致版本矩阵地狱
- 按分层机械切仓 —— 会切断团队边界（Conway）

---

## Decision

Date: 2026-10-19

Context: `diesel_platform_driver_livox` 直接封装 Livox SDK2，需要确定 SDK 是否
fork 到组织、如何固定版本、开发机与实机如何取得 SDK。

Decision:
- **不 fork、不使用 git submodule、不使用 FetchContent**；Livox-SDK2 无源码修改，
  构建参数（CMake policy、`-include cstdint`）由脚本处理，不构成 patch；
- 在 `.repos` 中 pin `third_party/livox_sdk2` 到 commit
  `f5d9375f84efe2b15bc0a052d3e18482ed13adf4`（v1.3.1）；
- SDK 放在 `src/` 之外，配合 `third_party/COLCON_IGNORE` 与
  `colcon build --base-paths src`，避免被 colcon 当成包；
- 开发机用 `scripts/build_livox_sdk2.sh` 装到
  `~/.cache/diesel-platform-prefix/livox-sdk2`；实机镜像固定
  `/opt/diesel/livox-sdk2`；
- 驱动 CMake 默认 `DIESEL_BUILD_DRIVER_LIVOX=OFF`（stub + mock）；
  启用真实 SDK 时用 `ON` + `PREBUILT` + `LIVOX_SDK2_ROOT`。

Reason:
- 组织规范明确禁止 submodule，厂商 SDK 源码/二进制不得入库；
- 不修改上游时 fork 只会增加同步与许可维护成本；
- `.repos` + 私有前缀让开发机、CI、实机使用同一 commit，且仓库保持干净。

Alternatives:
- fork `Livox-SDK2-foray-fork`：仅在未来必须打 patch 时启用；
- FetchContent：configure 阶段隐式联网，pin 绕过 `.repos` 单一清单；
- 系统包管理器：版本不可控，只能作为次要 `SYSTEM` provider。

Rejected:
- 把 SDK 源码或 `.so` 提交进任何仓库；
- 在 `src/` 下放置第三方 SDK 源码；
- 开发测试强制依赖真实 SDK。

---

## Decision

Date: 2026-10-23

Context: `diesel_platform_driver_hikvision` 需要海康 MVS SDK（闭源，无公开源码，
无法像 Livox-SDK2 那样自行构建）。上一轮决策（2026-10-19）写明「厂商 SDK 源码/二进制
不得入库」，对闭源 SDK 不成立：实机与 CI 必须能拿到二进制，否则无法构建真实驱动。

Decision:
- MVS SDK（7 个头文件 + amd64/arm64 主库 `libMvCameraControl.so`）放在**组织私有仓**
  `ZQU-Foray/mvs-sdk`（private），`.repos` 中 pin `third_party/mvs_sdk` 到 commit
  `353b584614f42fc286b9f684735f6479401e63d6`（V4.1.2.2 + 插件/打包脚本）；
- 该仓**只承载分发**：不含业务代码、不参与 colcon、不被任何产品源码仓包含；
  访问边界由 private 可见性提供，不公开托管、不再分发；
- **传输层插件不入库**（体积大、随官方包版本变化）：由
  `third_party/mvs_sdk/scripts/install-plugins.sh` 从官方安装包按架构补齐，
  `make-bundle.sh` 可打成 tar.gz 分发；
- 开发机用 `scripts/install_mvs_sdk.sh` 装到
  `~/.cache/diesel-platform-prefix/mvs-sdk`，实机镜像固定 `/opt/diesel/mvs-sdk`；
- 驱动 CMake 默认 `DIESEL_BUILD_DRIVER_HIKVISION=OFF`（stub + mock），启用时
  找不到 SDK 必须 `FATAL_ERROR`。

Reason:
- 闭源 SDK 的二进制只有两种取得方式：厂商安装包（版本不可控、含 GUI 工具、
  CI 无法复现）或自建分发仓；后者才能让开发机、CI、实机 pin 同一份字节；
- 拆分「主库入库 / 插件脚本补齐」既满足可复现，又避免几 MB 的插件与官方包重复存储；
- **修订 2026-10-19 条目**：其中「厂商 SDK 二进制不得入库」收敛为
  「不得入**产品源码仓**」；闭源 SDK 的二进制统一收敛到组织私有分发仓。
  Livox 仍维持「不入库」——它可从源码构建，不需要分发二进制。

Alternatives:
- 只依赖系统 `/opt/MVS` 官方安装：版本不可控，CI 无法复现构建；
- 把二进制放进 `diesel_platform` 产品仓：违反分层与源码仓纯净，且下游全部拖大。

Rejected:
- 把 MVS 二进制提交进任何**产品源码仓**；
- 把传输层插件提交进 `mvs-sdk`（体积大且与官方安装包重复）；
- 公开托管 MVS 二进制（违反海康许可与组织合规）。


---

## Decision

Date: 2026-11-12

Context: `.repos` 此前只 pin 了两个厂商 SDK。上游 ROS 包（`pb2025_*`、`rmoss_*`、
`sdformat_tools`、`small_gicp`）没有入账，而本地 `diesel_ws` 里已经有一棵**跑通过**
仿真链的树（`diesel_simulation` PR #6 / #7 的验收回执出自这棵树）。不记下来，
这棵树只能靠 detached HEAD 考古；M2「可复现基线」也无法验收。

Decision: 把 7 个上游 ROS 包写进 `src/`、`small_gicp` 写进 `third_party/`，
**commit 取自该沙箱的实测 HEAD**（不是上游最新）。新增 `scripts/check_repos_drift.sh`，
按 **URL** 比对工作区实际 commit 与 `.repos`。自研仓 `diesel_localization` 暂不入账，留 M4。

Reason:
- pin 的依据必须是「跑通过的那一份」：换到上游最新等于把已验证基线换成未验证基线
- 按 URL 比对而非路径：沙箱把 `small_gicp` 放 `deps/`，本仓规范是 `third_party/`，
  同一 commit 换个挂载目录不构成漂移，路径比对会制造假阳性
- 自研仓的 pin 必须指向 `dev` 的 commit；`diesel_localization` 的实现此刻还在未合分支
  （PR #10），pin 过去等于把未评审代码写进基线

Alternatives:
- 等 M2 正式启动再一次性整理 —— 沙箱是当前唯一证据来源，删了或重装即永久丢失
- 只记 URL 不记 commit —— vcstool 的 `version` 字段必填，不可行

Rejected:
- 用分支名（`dev`/`main`）替代 commit —— 违反 §5.1「pin commit，不用分支」

Consequences:
- `vcs import src < .repos` 可重建等价树；漂移由脚本兜底（负向自检：改一个 pin → exit 1）
- `mvs_sdk` 是私有仓，重建需要 GitHub 凭据；未导入时脚本报「未导入」而非漂移
- 沙箱里多出来的 `diesel_localization` 会被报「未入账」，这是 M4 之前的预期状态

## Decision

Date: 2026-11-12

Context: 宿主从容器改为直接部署 ROS 2 后，编译本来依赖一个临时沙箱目录（旧 `diesel_ws`），
而那棵树不在任何仓库里：删掉它，`diesel_simulation` 的 launch 立刻报
`package 'point_lio' not found`。把沙箱的依赖清单搬进本仓 `.repos` 后，重建仍连续踩两个坑：
`vcs import` 不跟进上游包的 submodule；`small_gicp_relocalization` 找不到 `small_gicp`
就 `FetchContent` 去 GitHub 拉 **master**（浮动，离线直接失败）。

Decision: 构建根就是本仓本身。`scripts/import_repos.sh` 导入后自动对带 `.gitmodules`
的上游仓执行 `git submodule update --init --recursive`；`scripts/colcon_build.sh` 先把
`.repos` pin 住的 `third_party/small_gicp` 装进 `third_party_install/`，再用
`FETCHCONTENT_SOURCE_DIR_SMALL_GICP` + `CMAKE_DISABLE_FIND_PACKAGE_small_gicp` 让
`small_gicp_relocalization` 走本地源码。宿主缺系统依赖时用
`DIESEL_SKIP_PACKAGES` 显式跳过个别包，不写死 skip 列表。

Reason:
- 沙箱不可复现：它的二进制来自容器时代，源码树又不在版本控制里，任何文档都无法重建
- submodule 是上游包自己的 pin，本仓 `.repos` 只管到父仓 commit，不补这一层就等于
  缺了 `point_lio` 等 7 个包——这是「pin 了却编不出」的假闭环
- `FetchContent` 的 `GIT_TAG master` 违反 §5.1「pin commit，不用分支」，必须绕开
- 上游 CMake 认裸目标名 `small_gicp`，pin 住的 small_gicp 导出 `small_gicp::small_gicp`；
  让 `find_package` 命中只会得到 `-lsmall_gicp` 而丢 include，因此固定走 FetchContent

Alternatives:
- 把 7 个 submodule 也写进 `.repos` —— 它们嵌在父仓目录内，会让 `vcs import` 与父仓
  checkout 打架；上游已经用 submodule pin 住，跟随即可
- 用 `--packages-skip` 写死在脚本里 —— 宿主差异被固化进仓库，别人换了机器反而编不全

Rejected:
- 继续依赖外部沙箱目录 —— 用户已要求清理，且它不是仓库、不可复现
- 关掉 `small_gicp_relocalization` —— 它是重定位链路的一部分，砍掉等于砍需求

Consequences:
- `scripts/import_repos.sh` 会多花约 1.5 min 拉 submodule；离线环境需要预置
- `image_common`（提供 `camera_info_manager`）也在同一次改动里入账：它不在 ROS 2 base
  安装里，`rmoss_cam` 一缺就编不出，宿主又没有 sudo 装 apt 包；按源码 pin 后
  `scripts/colcon_build.sh` 在无 sudo 的机器上也能全量通过（实测 38 个包）
- 全量 `scripts/colcon_build.sh` 在宿主实测 31 个包通过（跳过 `rmoss_cam`/`rmoss_gz_cam`）
- 起链回执：`ready=PASS ready_delay_s=0.94 lidar_s=0.09 localization_s=0.94
  bt_navigator=active controller_server=active last_state=OK`
- **已知未决**：同一棵树里 `accept.py a2` 的 `max_xy_err` 为 4.7~6.2 m（yaw 27°~120°），
  配准无「无有效对应」、退化仅 2/6 级、`lost=0`，与 M11 时的 0.039 m 不符，
  怀疑与点云/物理参数（新编 `rmoss_gz_plugins`/`point_lio`）或 truth 帧对齐有关，待查

---

Date: 2026-11-12

Context: Diesel 迁移的命名门禁 `scripts/check_naming.sh` 从落地起就没真正生效过 ——
第 24 行只剩一个孤立的 `X`（白名单赋值在复制时丢掉），`$WHITELIST` 为空导致
`grep -Ev ""` 匹配所有行，门禁对任何残留都 exit 0。CI 的 `naming` 作业因此一直「绿」，
P3 审计里「11 个仓白名单外无旧命名残留」的结论当时其实没有证据支撑。

Decision: 补回白名单赋值与逐条理由注释；白名单为空时**直接 exit 2**（宁可报错也不要
静默放行）；git 模式排除脚本自身（它的检测模式与说明文字必然含旧名，会自己命中自己）；
CI 的 `naming` 作业加一步「注入一条含旧名的探针，门禁必须失败」的自检。

Reason:
- 一个「永远通过」的门禁比没有门禁更危险：它把「没检查」伪装成「检查通过」。
- 静态名单 + 空值保护 + 负向自检三件套，才让门禁的绿有意义；只做正向跑通是测不出空壳的。
- 修复后逐仓复跑（含 `.dsh-tmp` 下的 interfaces/vision/auto_aim/ml）：11 仓全部 exit 0，
  说明改名本身确实是干净的，错的只是那道验证。

Alternatives:
- 把白名单内联进命令行（少一个变量）：避开空值问题，但失去空值保护，故不取
- 只修赋值不加自检：同类空壳仍可能复发

Rejected:
- 在门禁里放行「含旧名的注释行」：等于给残留开后门，且注释行里也出现过真残留

## Decision/Date: 2026-11-14

Context:

视觉前后端分家后，两个仓改名（`diesel_vision`→`diesel_vision_frontend`、
`diesel_auto_aim`→`diesel_vision_backend`），并新增了 `diesel_interfaces` 的视觉契约。
`.repos` 里自研仓一直是注释示例、`VERSIONS.md` 的自研仓表还是旧仓名，整机 tag 一旦开始
打就无从复现。

Decision:

`.repos` 按依赖自下而上 pin 四个自研仓到各自 dev 上已过 CI 的 commit：
`diesel_interfaces@752f8a4`（视觉契约 v0.1.0 草案）、`diesel_platform@58e617f`（提供
`diesel_platform_core`）、`diesel_vision_frontend@ac11181`（多目标检测抽象）、
`diesel_vision_backend@b97bed6`（融合与 WorldSnapshot）。`VERSIONS.md` 的自研仓表同步改为
新仓名并记同一组 commit。

Reason:

- 后端现在 link `diesel_platform::link`，前端要 ONNX Runtime：只 pin 两个视觉仓而不 pin
  它们真正的依赖，`vcs import` 出来的工作区根本编不过。
- pin commit 而不是分支，是因为整机 tag 要能复现；分支会漂。
- 两个仓的 dev 都已过四项 CI，pin 它们等于 pin 一个可验证的状态。

Alternatives:
- 只 pin 视觉前后端两仓：工作区缺 `diesel_platform_core`，后端配置阶段就失败
- pin 分支 `dev`：无需随提交更新，但整机 tag 失去可复现性

Rejected:
- 继续把自研仓留在注释里：`.repos` 看起来完整，实际拉不出可构建的工作区

Source:
- PR #8/#2（两仓收敛）→ 仓改名 → PR #9/#3（仓名与包名迁移）
- PR #5（`diesel_interfaces` 视觉契约）、PR #10（`diesel_vision_backend` 融合与快照）

---

## Decision

Date: 2026-12-06

Context:

`scripts/check_repos_drift.sh` 实测：**未导入 5 项**（`third_party/mvs_sdk`、
`diesel_interfaces`/`diesel_platform`/`diesel_vision_frontend`/`diesel_vision_backend`）、
**未入账 1 项**（`diesel_localization`，本地 remote 经 `ghproxy.net` 反代）。也就是说本仓
`.repos` 已经写不进「一棵能编的工作区」：手工 clone 过的自研仓只在某人机器上存在，
换台机器 `vcs import` 出来的 `src/` 里没有任何 `package.xml`。同时 `diesel_platform@58e617f`
已经不是任何已生效的 dev 提交（PR #7 合并后 dev 又被 #6、#8 推进），
`diesel_navigation`/`diesel_decision`/`diesel_robots` 三仓也从未入账；本地
`src/image_common` 同样停在非 pin 的 `39055ff`。

Decision:

1. **自研仓全部入账，pin 一律用完整 40 位 SHA。** 新增 `diesel_localization@7f4d81a`、
   `diesel_navigation@66c2e5a`、`diesel_decision@490fde0`、`diesel_robots@3311fe5`；
   原有四条从 7 位短 SHA 补成完整 SHA。
2. **`diesel_platform` 由 `58e617f` 前进到 `403f408`**（PR #8 合并后的 dev 头）。
3. **`diesel_localization` pin 到 dev 头而不是本地原有的 `f48cbaa`**：本地检出停在
   `feat/diesel-naming` 分支的 `f48cbaa`，它是 dev 的祖先（PR #11 已合并），后面还差
   PR #12（文档口径）与 PR #13（可观性投影只作用于配准修正量 + 力臂口径统一）两轮修复。
4. **`diesel_decision` / `diesel_robots` 入账**（dev 上 0 个 `package.xml`），
   **`diesel_ml` 不入账**。
5. 本地 `src/diesel_localization`、`src/image_common` 的 `origin` 由反代 URL 改回直连 URL，
   检出对齐到 pin（`7f4d81a` / `2877505`）。

Reason:

- **短 SHA 本身就是漂移。** 漂移检查把 `vcs export` 吐出的完整 SHA 与清单里的短 SHA
  直接字符串比对；只要清单写 7 位，干净工作区也会被判「漂移」——11 月的自研仓入账从未
  在干净树上验证过（只看过本机那棵手工 clone 的树，而它本身缺 5 个仓）。
  实测：拿旧清单检查一棵刚按新清单 `vcs import` 的干净树，8 条自研仓全部报漂移。
  改成完整 SHA 后同一棵树 `结论：19 条 pin 无 commit 漂移（未导入 0 项，未入账 0 项）`。
- **`diesel_platform` 为什么换 `403f408`**（§6.3 要求说明换版本理由）：旧 pin `58e617f`
  是 PR #7 的合并提交，此后 dev 被 PR #6（GigE 相机 tick 频率）与 PR #8（B0–B8 缺陷修复，
  含 `livox` 回调类型、`FramePool` 并发用例等 8 类修复）推进；pin 在 `58e617f` 等于把
  已知缺陷钉进基线。`403f408` 是 PR #8 合并后的 dev 头、CI 全绿，且本工作区 `build/` 里
  的 `diesel_platform` 包就是它编出来的——换 pin 不引入任何未验证代码。
- **`diesel_localization` 为什么 pin `7f4d81a`**：同一原则的延伸——pin 的是「跑通过 /
  已评审的那一份」。本地那棵只走到 PR #11；dev 头多了 PR #12（文档口径）与 PR #13
  （投影只作用于修正量）两轮已合修复，11 个 CI 作业全绿。
- **反代 URL 不影响判定。** 检查脚本的 `normalize()` 会先剥掉 `https://<反代>/` 前缀，
  所以清单写直连、检出走反代也不报「未入账」。但 `vcs import` **不剥前缀**：目录已存在
  且 origin 与清单 URL 不同时直接 `Path already exists and contains a different repository`
  并 exit 1。因此把检出 origin 统一改回直连，`scripts/import_repos.sh` 在新老机器
  上都是幂等成功的。
- **两仓均属组织公开仓。** 升级为私有后再改 URL，只是下载路径不同、不影响判定。
- **`diesel_decision` / `diesel_robots` 入账的理由**：§4 要求「任何 fork 都要在元仓 `.repos`
  里可见」。这两仓没有 `package.xml`，入账不增加可编译包，但整机 tag 必须能说清
  「场上用的是哪一版决策文档 / 装配文档」。代价为零（`vcs import` 两个空仓）。
- **`diesel_ml` 不入账的理由**：它是视觉模型训练工具仓（`src/` + `dataset/`，PRIVATE），
  进 `.repos` 意味着每台实机/CI 都拉一份训练代码与数据目录结构；元仓的「可复现」只覆盖
  运行期依赖，训练产物（权重）本来就不入库（与 2026-10-23 条目「二进制不得入产品源码仓」
  的既有口径一致）。若日后 `diesel_vision_frontend` 的模型产物需要追溯到训练 commit，
  再以 `model: <snapshot>` 的形式补入。

Alternatives:

- 保留 7 位短 SHA 并改 `check_repos_drift.sh` 做前缀比对：改比对逻辑=动一个已被 CI 与
  decision 依赖的门禁语义，且短 SHA 本身仍有歧义风险；改清单成本更低、更符合 §5.1
- `diesel_platform` 继续停 `58e617f`：与「本机跑的就是 `403f408`」矛盾，漂移检查会在
  本工作区红；若改本地检出去迁就 `58e617f`，等于回退已知缺陷
- `diesel_localization` 固定 `f48cbaa`（按「本机能跑的 commit」）：则立即与本地检出之外的
  任何机器不一致，且丢掉 PR #13 的口径修复
- `diesel_ml` 也入账：整机 tag 更「完整」，但把训练仓塞进运行期依赖清单

Rejected:

- 让漂移检查「容忍短 SHA」——门禁越宽松，漂移越容易藏
- 把 `diesel_localization` 的清单 URL 写成 `ghproxy.net` 反代形式——反代只对作者本机可用，
  且它只是下载路径不是仓库身份
- 在 `diesel_ws` 里再加一份「本地 clone 列表」文档——两处清单必然再次漂移

Consequences:

- `vcs import --input .repos <干净目录>` 19 条全部拉通（含私有 `mvs-sdk`），
  干净树上 `scripts/check_repos_drift.sh` → `19 条 pin 无 commit 漂移（未导入 0 项，未入账 0 项）`
- 本工作区 `scripts/import_repos.sh` exit 0、同结论；负向自检（把 `diesel_platform` 改回
  `58e617f`）→ 报漂移、exit 1
- 全量 `scripts/colcon_build.sh`（`DIESEL_SKIP_PACKAGES="rmoss_cam rmoss_gz_cam"`）：
  20 个包完成；`diesel_vision_frontend` 停在 configure（宿主未装 ONNX Runtime，既有约束），
  其余为级联中止——**不是**本次 pin 变更引入的。因此「`diesel_localization@7f4d81a`
  在本工作区编过」只在 `diesel_localization_core` 一层有证据，`_map` 因级联未跑
- **仍未验证**：`.github/workflows/ci.yml` 的 `build-ros2` 作业并不执行 `vcs import`，
  只在本仓自身跑 `colcon build`；`diesel_ws` 把 `src/` 列入 `.gitignore`，CI 检出后
  `find . -name package.xml` 为空，作业永远跳过。「集成 CI：按 `.repos` 拉全量 → 全量 build」
  （§6.4）仍是空的，需要另开任务补工作流——本次不顺手改 CI（超出 .repos 漂移范围）
- 私有仓凭据：`mvs-sdk` 需 GitHub 凭据。本机 `~/.gitconfig` 已配
  `credential.https://github.com.helper = !/usr/bin/gh auth git-credential`；全新机器需先
  `gh auth login` 或 `gh auth setup-git`（`~/.gitconfig` 只读时该命令会失败，需手工加这条
  helper 配置）。

---

## Decision

Date: 2026-12-06

Context:
`diesel_interfaces` 的视觉前后端契约已从 `0.1.0 draft` 冻结为 `1.0.0 frozen`（PR #6，合入
dev 头 `9235f49`，冻结本体是 `0c5e3d8`）。但本仓 `.repos` 里 `src/diesel_interfaces` 仍 pin 在
`752f8a4`（v0.1.0 草案，PR #5）——这是上一轮「先入账、契约冻结后再前进」的时序遗留。
下游目前都在用各自的内部表示（如 `diesel_vision_backend` 的
`include/diesel_vision_backend/observation.hpp`，注释写明「字段语义与 protocol/vision.yaml 一一
对应」，计划在 I8 接入 ROS 包后删除），契约类型本身还不驱动任何下游编译。

Decision:
`.repos` 的 `src/diesel_interfaces` 由 `752f8a4` 前进到 `9235f49`（PR #6 合并后的 dev 头），
`VERSIONS.md` 自研仓表与「当前」小节的短 SHA 同步为 `9235f49`，`plan.md` 补一句后续说明。

Reason:
- (a) **pin 合并提交而不是冻结提交 `0c5e3d8`**：本仓既有口径是「pin dev 上已过 CI 的
  commit」（见上一节 2026-12-06 条目对 `diesel_platform@403f408` 的处理——pin 的是 PR #8 的
  合并提交而不是分支上的功能提交）。`0c5e3d8` 是功能分支上的提交，`9235f49` 才是 dev 上那个
  被 CI 与评审覆盖过的状态；两者内容逐字相同，但没有理由让 `.repos` 去钉一个不在 dev 上、
  将来也无法从 dev 线性追溯的提交。
- (b) **现在推进不会破坏构建**：已 grep 全工作区，`diesel_platform` / `diesel_vision_frontend` /
  `diesel_vision_backend` / `diesel_robots` / `diesel_navigation` / `diesel_decision` 没有任何一个
  include `generated/vision.hpp`，也没有引用 `kVisionProtocolVersion`（全仓唯一命中就是
  `generated/vision.hpp` 自身）。两次提交之间 `generated/` 下的**代码**只差版本号常量与注释：
  枚举值、字段名、字段顺序、容量常量（`kVisionMax*`）一一未变；`protocol/vision.yaml` 的 163 行
  改动全部是文档化缺失值语义（未解算时 NaN 而非 0、`frame_id` 不得空串等）与 status 词汇。
  因此即使某仓将来直接 include 该头文件，也只有版本号会变。
- (c) **pin 的语义变了**：以前 pin 的是一个「字段可自由增减、不承诺任何兼容」的草案——它随时
  可能被推翻，pin 它只有「能 import 出来」的意义。现在 pin 的是一个 frozen 契约：加可选字段走
  1.x，其余不兼容改动升 2.0+ 并给兼容期。`.repos` 这条 pin 从此承担「整机 tag 承诺的跨进程
  接口版本」这一职责，而不只是「能拉下来一个仓」。

Alternatives:
- 继续 pin `752f8a4`：工作区自洽（漂移检查 EXIT=0），但整机 tag 记录的是一条已被作废的草案，
  任何按 `.repos` 重建的工作区都会拿到 `kVisionProtocolVersion = "0.1.0"` 的头文件
- pin 冻结提交 `0c5e3d8` 本身：语义上最「精确」，但打破「pin dev 上已过 CI 的 commit」的既有
  口径，且与 `diesel_platform@403f408` 的处理方式不一致，一处两制
- 等 I8 接入 ROS 包后再一起推进：把一次纯元数据的推进拖到有下游消费者之后，风险反而变大

Rejected:
- 顺手删掉 `diesel_vision_backend` 内部的 `Observation` 结构、改用它 include 生成出的头文件：
  那是 I8 的工作（需要先接 ROS 包），混进 pin 变更会让一次「改清单」的 PR 变成接口重写

Source:
- PR #6（`diesel_interfaces` 视觉契约冻结为 v1.0.0）：dev 头 `9235f49` = 父提交 `752f8a4` + `0c5e3d8`
- PR #5（`diesel_interfaces` v0.1.0 草案），即本轮被替换掉的那个 pin
- 上一节 2026-12-06 条目（依赖漂移收口）与 2026-11-14 条目（自研仓首次入账）

---

## Decision

Date: 2026-12-06

Context:

`README.md` 的接口表写着「集成 CI：按 `.repos` 拉全量 → 全量 build → 集成测试」，但实际
没有任何作业在做这件事。`.github/workflows/ci.yml` 的 `build-ros2` 按组织模板「空仓库必须
绿灯」的原则，先 `find . -name package.xml` 判断是不是 ROS 仓；而本仓是元仓，`src/` 又写在
`.gitignore` 里，CI 检出后找不到任何 `package.xml`，于是作业恒跳过，却显示为绿（实测
19–22 秒 pass，一行代码都没编）。这是**假绿**：CI 的绿色只证明「没有文件需要检查」，
不证明「`.repos` 钉住的这棵树能编」。

Decision:

- **新建独立的 `.github/workflows/integration.yml`，不动 `ci.yml` 的 4 个通用作业**。
  集成语义要求「全量 build 失败即红」，与模板的「空仓库必须绿灯」天然冲突；两条原则
  放进同一个文件必然互相妥协，所以按作业而非按文件隔离。
- 集成作业**不做探测**：本仓的结构是已知的（`.repos` + `scripts/`，`src/` 由 vcs 生成），
  它自己 `vcs import`、自己装 rosdep、自己 `colcon build`，任何一步失败即红。
- 私有仓（`third_party/mvs_sdk`）用 `github.token` 经 `extraHeader` 注入拉取，
  **拉不到只发 warning、不红**。依据：默认构建 `DIESEL_LIVOX_SDK=OFF`、
  `DIESEL_BUILD_DRIVER_HIKVISION=OFF` 走 stub，MVS 头文件不参与编译；而且组织私有仓对
  `GITHUB_TOKEN` 不可见，fork PR 根本拿不到——让「缺一个构建不用的 SDK」把集成 CI 染红，
  红得没有信息量。
- `diesel_vision_frontend` 在 CI 里用 `--packages-skip` 跳过。跳过**不是绿**：
  `build.sh` 把差额写进 step summary、发 `::error`，并让**作业本身失败**——
  「编不了」当天就该红，而不是指望读者去翻摘要。原因见下面 Consequences 的
  ONNX 实测，以及 2026-12-14 条目。
- `colcon test` **暂不启用**：当前 pin 上测试未全绿，workflow 里留 TODO 注释说明，
  不放假通过。
- 不缓存（ccache / apt / docker layer）：集成 CI 的价值是「干净机器上从零能编成」，
  缓存会把「依赖没写进 `.repos`/rosdep」这类问题藏起来。首跑约 8–10 分钟，可接受。

Reason:

- 把「跳过」与「通过」分开：`scripts/colcon_build.sh` 在 `src/` 为空时 `exit 0`，那是
  开发机的便利；接进 CI 就是假绿。所以 `.github/ci/build.sh` 先断言「包发现成功且非空」
  （`src/` 缺失、`colcon list` 失败、零个包都 `exit 1`），跑完再比对「应构建集」与
  「跳过集」，跳过集非空就写 step summary 并 `exit 1`。
- 另起 `.github/ci/import_repos.sh` 而不改 `scripts/import_repos.sh`：开发机缺 MVS 应
  `exit 1`（让人去配凭据），CI 应降级；同一份脚本两种口径会把条件判断写进开发路径。
- 漂移检查放在构建**之前**：构建的是不在整机 tag 里的树，编译 8 分钟才发现没有意义。
- `vcs import` 之后立刻断言三件事，否则就是另一种假绿：`src/` 下确有 `package.xml`；
  父仓的 submodule 已初始化并落在父仓记录的 pin 上（`vcs import` 只 checkout 父仓，
  `pb2025_sentry_nav` 的 7 个 submodule 不跟进来，colcon 会少 7 个包而没人报错）；
  `.repos` 的 19 条 pin 每条都在磁盘上落地。

Alternatives:

- 直接改 `ci.yml` 里的 `build-ros2`：模板会在上游更新，本仓偏离模板后每次同步都要手工
  重放；而且该作业的探测逻辑对其他仓仍是对的。
- 把 `src/` 从 `.gitignore` 移除、改成入库：等于把 19 个仓的源码复制进元仓，与「元仓零
  业务代码」的定位直接冲突。
- 用 `gh` CLI 或 PAT secret 拉私有仓：需要额外凭据运维，而 `github.token` 已经够用；
  PAT 只能覆盖「非 fork」场景，fork PR 依然拿不到。

Rejected:

- 把 `diesel_vision_frontend` 从构建里**直接删掉**：那会让「前端编不过」变成永久不可见。
  现在是明确列出「未构建」，差额恒被打印。
- 在 CI 里 `apt install onnxruntime-dev` 或从源码编 ONNX Runtime：前者在 Ubuntu 22.04
  仓库里不存在，后者是 20 分钟以上的 C++ 大构建，且会引入一个不受 `.repos` 管控的版本。
- 用 `continue-on-error: true` 包住 `colcon build`：这正是要修掉的假绿本身。

Consequences:

- **ONNX Runtime 实测结论（推翻了「pip 包装完就有 C++ 头文件」的假设）**：
  `pip install onnxruntime` 的任何版本都**不包含** `onnxruntime_cxx_api.h`。
  实测 1.16.3（wheel 解包，`onnxruntime/capi/` 下只有 `pybind` 的 `.so` 与
  `libonnxruntime.so.*`）、1.18.1（无 Linux wheel）、1.19.2、1.22.0、1.23.2；
  `onnxruntime-gpu` 1.17.3 在 PyPI 上不可得；无 sdist。所以
  `ONNXRUNTIME_DIR=<site-packages>/onnxruntime/capi` **不能**让
  `src/diesel_vision_frontend/CMakeLists.txt:11-24` 的 `find_path` 过 configure。
  头文件只在 GitHub Release 的预编译包里，本机网络取不到（API 与 assets 均 404/reset）。
  `--packages-skip` 因此是当前唯一诚实选项；将来要启用，需要 CI 镜像预置 ONNX Runtime
  或把前端改成「无 ONNX 时降级为 stub」（属前端仓改动，不在本仓范围）。TODO 已写进
  `.github/ci/build.sh` 与 workflow。
- 本机完整验证（模拟检出：`git archive` 一份无 `src/` 的干净树）：
  `vcs import` → `src/` 下 45 个 `package.xml`；漂移检查 →「19 条 pin 无 commit 漂移」；
  `.github/ci/build.sh` → `BUILD_EXIT=0`，`Summary: 43 packages finished [7min 37s]`，
  step summary 列出 `diesel_vision_frontend` 为未构建。
- 负向自检：往 `src/diesel_navigation/src/astar_planner.cpp` 注入语法错误 →
  `BUILD_EXIT=2`、`Failed <<< diesel_navigation`；把 `.repos` 里一条 URL 改成不存在的仓 →
  `.github/ci/import_repos.sh` `exit 1`、`错误：.repos 中的 src/sdformat_tools 未导入`。
- CI 实跑（PR #8，`ros:humble` 容器，run 47622411375，8m24s，绿）：
  `src/` 下 45 个 `package.xml`；逐条导入 18/19 成功（仅 `third_party/mvs_sdk`
  因组织私有仓对 `GITHUB_TOKEN` 不可见而缺，按设计降级为 warning）；
  `Summary: 43 packages finished [5min 23s]`；产出复核「预期 43 / 实际 43」；
  `diesel_vision_frontend` 以 `::warning` 显式列为未构建。

  > 本条与上一条「本机完整验证」都是 **2026-12-14 之前的口径**：当时 `build.sh` 对
  > 「有包被跳过」只发 `::warning`、作业仍判绿。2026-12-14 起跳过即失败，同样的输入
  > 会得到 `exit 1`（见下一条决策）。保留原文是为了留痕，不是现状描述。

- 容器内三处只在 CI 才暴露、已修掉的问题（本地都复现不出来）：
  1. `actions/checkout` 把 token 写进工作区 `.git/config` 的
     `http.https://github.com/.extraheader`，与脚本自注入的头叠加 →
     `remote: Duplicate header: "Authorization"` + HTTP 400。改为先清掉本地条目。
  2. rosdep 预检把上游 `package.xml` 骨架写进 `src/<path>/`，真正的导入看到
     「非空且非 git 目录」只能跳过 —— 这才是「只有前几条成功」的真因。
     骨架改放 `$RUNNER_TEMP/rosdep-skeleton`。
  3. `vcs import` 在容器里即便 `--workers 1` 仍并发，且 clone 依赖进程当前目录。
     改为逐条 `git init` + `fetch` + `checkout`，不依赖 vcstool 的并发行为。
- `rmoss_gz_plugins` 的 `CMakeLists.txt` 直接 `find_package(ignition-gazebo6/msgs8/
  transport11 REQUIRED)`，但 `package.xml` 未声明这些依赖，rosdep 永远装不到；
  连带 `diesel_platform_core`、`loam_interface`、`livox_ros_driver2` 一起 abort。
  属上游清单缺陷（应由上游修 `package.xml`），本仓 CI 显式装 Ubuntu 22.04 对应的
  Ignition Fortress 开发包补齐环境。
- `scripts/check_repos_drift.sh` 在 CI 里是空跑的：它靠 `vcs export --exact` 推断
  remote，而集成作业的检出是 detached、只拉单个 pin，vcs 整批报
  `Could not determine remote` → 19 条全计入「未导入」却仍打印「无漂移」并 exit 0。
  改为在导入脚本里逐条比 `git rev-parse HEAD` 与 `.repos` 的 `version`；
  `mvs_sdk` 只有在**未拉取**（连 `.git` 都没有）时才豁免该判定，否则会推翻「MVS
  缺失只警告」的取舍；已拉取但 HEAD≠pin 属于漂移，2026-12-14 起按失败处理。

---

## Decision

Date: 2026-12-14

Context:

PR #8 的审阅（review `6255933711`，被审 commit `c48309b`）指出：本 PR 一边在文档里写
「跳过 = 非通过」，一边让集成作业在「一个包都没枚举到」和「有包被跳过」两种情况下继续
显示绿色。具体四处：

1. `.github/ci/build.sh` 的 `--list-expected` 用 `2>/dev/null` 吞掉 colcon 的报错、
   用 `|| true` 兜住失败、空清单也 `exit 0`，而且该分支位于 `source
   /opt/ros/humble/setup.bash` **之前**。于是「colcon 拿不到包」被翻译成「预期 0 个包」，
   与「实际 0 个包」比较时 `0 -lt 0` 为假，整步通过。
2. 43/44 的实跑里 `diesel_vision_frontend` 被 `--packages-skip` 跳过，只写进
   step summary，作业仍判绿；而 `decision.md` 写「不是绿」、`plan.md` 写「绿」，
   两处文档自相矛盾。
3. `README.md` 的需求行被改成「→ 集成测试 **（待启用）**」，即把唯一的验收标准改成
   实现的现状。
4. `decision.md` 用「集成 CI」条目**整块替换**了 base 旧条目（`9235f49` pin 前进的
   依据），base 5 处 `9235f49` 在 head 变成 0 处，而 `plan.md`、`VERSIONS.md`、`.repos`
   都还在引用它。
5. `.github/ci/import_repos.sh` 的 MVS 豁免只看路径名：已拉取但 HEAD≠pin 也只发
   warning，与「漂移即红」的口径不符。

Decision:

- `build.sh` 把「枚举」与「构建」期间的失败口径统一为**失败即非零**：
  `src/` 缺失、`colcon list` 失败（不吞 stderr、不加 `|| true`）、枚举结果为空、
  跳过集非空、跳过名单覆盖全部包，五种情况都 `exit 1`；跳过项仍写 step summary
  与 `::error`（摘要用来说明红在哪，不承担判定）。
- `--list-expected` 与正式构建**共用同一份推导**（`list_packages()`），并且同样在
  `source` ROS 之后执行——清单不能是从「ROS 没 source、colcon 没跑起来」里得到的空集。
- `integration.yml` 的「复核构建产出」步骤只推导一次清单、落盘复用；显式判空
  （`expect == 0` 即 `::error` + `exit 1`），并保留 `install/setup.bash` 与
  逐包 install 前缀复核。
- `README.md` 恢复原需求「按 `.repos` 拉全量 → 全量 build → 集成测试」，
  不为实现方便放宽需求。
- `decision.md` 恢复被覆盖的 2026-12-06「`diesel_interfaces` pin 前进到 `9235f49`」
  条目（与 base 逐字节一致），新条目改为在其后**追加**；同时把本条 2026-12-06
  集成 CI 条目里「跳过只写摘要」的旧口径就地更正为「跳过即失败」，历史实跑数据
  加注「改动前口径」。
- MVS 豁免条件收紧为 `path == third_party/mvs_sdk && 目录无 .git`：只有「拉不到」
  （凭据问题）才降级；已拉取但与 pin 不一致按漂移报错。检出失败时清掉半成品
  `.git`，避免留下「有 `.git` 但 HEAD 不可解析」的空壳被误认为已拉取。
- 缺失判定用 `-e` 而非 `-d`：文件型 `.git`（`git worktree add` 出来的检出）也算
  「已拉取」；漂移循环里不再保留任何按路径名的豁免——没有 `.git` 的路径早已进
  `missing[]`、不会进 `drift[]`。`import_one` 遇到文件型 `.git` 直接放行，不
  `remote set-url`、不 `checkout`：那会改到**共享**父仓的 config 并把它的工作树
  切走；这棵检出是否对齐，交给后面的 pin 校验照常判。

Reason:

- 「空集」不是「零个失败」：`0 -lt 0` 恒假，任何用包数比较做断言的检查都必须先
  断言分母非零，否则构建状态与包发现能力脱钩。
- 摘要不是判定：红绿由退出码决定。把「编不了」写进摘要而作业仍绿，读者不翻摘要
  就永远看不到，等价于原来的假绿，只是多了一段文字。
- `README.md` 是唯一需求来源：需求行若跟着实现走，PR 就永远无法被证伪。
- 决策日志是留痕：覆盖式删除等于抹掉 `.repos` pin 前进的依据，而下游文档仍在
  引用那个 commit；要改口径就追加，不改旧账。
- 已拉取却与 pin 不一致，说明编译的是不在整机 tag 里的树，必须红；只有「拉不到」
  才是凭据问题，才允许降级。

Alternatives:

- 保留 `--packages-skip` 并在摘要里注明（旧做法）：已证明没人读摘要，且与
  `plan.md`/`decision.md` 的「非通过」表述冲突。
- 在 workflow 里写死「预期 43 / 实际 43」：数字随 `.repos` 漂移而变化，
  且与「跳过即失败」直接矛盾——43 是跳过 frontend 之后的数，不应该被当成目标。
- 让 `--list-expected` 保持「空集返回空」、只在 workflow 判空：等于把同一条
  不变式写在两个地方，任一处改坏都会重新变绿；现在脚本自身就不允许空集。

Rejected:

- `continue-on-error: true` 包住构建：这就是要修的假绿。
- 把 `diesel_vision_frontend` 从 `src/` 里删掉：让「前端编不过」永久不可见。
- 把 MVS 的漂移判定继续降级为 warning：会让「编译的不是 pin 的树」这种错误
  继续以绿收场，与本 PR 的立意相反。

Consequences:

- 集成作业在 ONNX Runtime 进入 CI 镜像之前**预期为红**：红的原因会以
  `::error title=有包未构建（判为失败）` 与 step summary 点名
  `diesel_vision_frontend`，而不是安静地绿。
- 负向自检（本地复制一份 worktree + stub `colcon_build.sh`，逐个场景跑）：
  `src/` 缺失 → `--list-expected` 与正式构建都 `exit 1`；`src/` 存在但零个包 →
  两者都 `exit 1`；`colcon` 枚举失败（stub 返回 3）→ stderr 原样透出、`exit 1`；
  `DIESEL_SKIP_PACKAGES` 覆盖全部包 → `exit 1`；默认跳过 frontend → 摘要写全、
  `::error`、`exit 1`；跳过名单不含任何包 → `exit 0`。
- 该口径下「预期 43 / 实际 43」不再是绿色证据：它是「已经少了 1 个包」的状态，
  只是当时没有被判失败。
- 文件型 `.git`（git worktree）自检：worktree 对齐 pin → `exit 0`；worktree 的
  HEAD≠pin → `exit 1` 并报「漂移」。修复前的版本在后者返回 0（`! -d .git` 把
  worktree 误判成「未拉取」而降级成 warning），该假绿已消除。

Source:

- PR #8 审阅 `6255933711`（CHANGES_REQUESTED，commit `c48309b`）
- 本文件 2026-12-06「集成 CI（新工作流）」条目与「`diesel_interfaces` pin 前进」条目
- `README.md`「接口」表；`plan.md` 集成 CI 段；`AGENTS.md`「README 是唯一需求来源」

---

## Decision

Date: 2026-12-14

Context:

issue #19 要求把集成构建的架构从「只在 x86_64 上跑」改成「amd64 与 arm64 都是受支持
的构建目标」。`integration.yml` 此前固定 `runs-on: ubuntu-22.04`，arm64 属于
「没验证过」而不是「不支持」，而且没有任何东西会发现这件事——与 PR #8 修掉的
「作业跳过却显示为绿」是同一类缺陷。本 PR 只做 issue #19 的 P0 骨架：矩阵、架构断言、
并发键、作业名；不改 `.github/ci/*.sh`，不补 arm64 依赖，也不开 `diesel_vision_frontend`
的真实编译。

Decision:

- 矩阵用 `include` 列出两条腿：`amd64` → `ubuntu-22.04`、`arm64` → `ubuntu-22.04-arm`；
  `runs-on: ${{ matrix.runner }}`，作业名 `集成构建（${{ matrix.arch }}）`，
  `fail-fast: false`。
- 矩阵按事件在**展开阶段**筛选：`include` 由 `fromJSON(...)` 生成，PR 只有 amd64
  一条腿，push 与 workflow_dispatch 两条腿都跑。不用 `continue-on-error`，也不用
  job 级 `if` 把 arm64 腿变成 skipped：前者会把红灯吞成绿灯，后者会在 PR 检查列表里
  留下一个含义模糊的 skipped 条目。
- 每条腿的**第一步**断言 `dpkg --print-architecture == matrix.arch`，不一致即
  `::error` + `exit 1`；断言放在 checkout 之前，不依赖工作区内容。
- `concurrency` 从 workflow 层下移到 job 层，group 追加 `matrix.arch`：matrix 上下文
  在 workflow 层不可用；而两条腿共享同一个 group 且 `cancel-in-progress: true`
  会互相取消，表现为「随机只有一条跑完」。
- `README.md` 接口表的需求行补「amd64 + arm64 双架构」，作为**需求变更**在 PR 正文
  标注待追认；不把「集成测试」改成「待启用」，也不按实现现状放宽需求。

Reason:

- 架构断言是唯一能证明「arm64 真的跑在 arm64 上」的证据。runner label 拼错、Runner
  池回落或将来换自建 Runner 时，作业会以 x86 跑完并报成 arm64 绿；没有断言就无法
  区分「跑了」与「跑的是另一条腿」。
- 事件级矩阵筛选把「PR 只跑一路」表达成矩阵本身的事实：不存在的腿不会被误读成
  「跑过且绿」，也不会产生 skipped 噪音；push / dispatch 的两条腿则是完整覆盖。
- `fail-fast: false` 是刻意的：一条腿失败不应该把另一条腿的信息一起抹掉。
- 并发键带矩阵维度是必要的：同一 ref 上两条腿若共享 group，谁先启动谁取消谁，
  结果不可预期。

Alternatives:

- PR 也跑双腿：覆盖更全，但单腿约 15–20 分钟，PR 反馈时间翻倍；issue #19 §设计 6
  建议 P0 先只跑 amd64，待两腿稳定后再讨论。
- job 级 `if: matrix.arch == 'amd64'` 在 PR 跳过 arm64 腿：矩阵仍展开两条，PR 检查
  列表出现 skipped 的 arm64 条目；本 PR 选择在展开阶段就筛掉。
- `workflow_dispatch` 加 `arch` 输入（issue #19 §设计 6 提到）：P0 不引入，dispatch
  直接跑双腿；需要单腿时再作为后续增量。

Rejected:

- `continue-on-error: true` 包住 arm64 腿：把架构问题重新变回「绿但没验证」。
- arm64 缺依赖时自动降级为 warning：与「跳过 ≠ 通过」冲突。
- 交叉编译或 QEMU：issue #19 的非目标，牺牲真实性与速度。

Consequences:

- PR 事件的检查列表只有 `集成构建（amd64）`；push 到 `dev`/`main` 与手动 dispatch 才会
  出现两条腿，名字可区分。注意 `pull_request.branches` 过滤的是 **base 分支**：本 PR
  的 base 是 `fix/integration-ci`，不在 `[main, dev]` 里，所以 PR #20 自身不产生任何
  检查；单腿行为要在 base 为 `main`/`dev` 的 PR 上才可见。
- 2026-12-14 用 `workflow_dispatch` 在分支上实跑（run `49295212987`，commit
  `99d3def`）：两条腿并发启动且作业名可区分；`dpkg --print-architecture` 分别输出
  `amd64` / `arm64`；arm64 上 ignition 系列 apt、全量 rosdep 与 `vcs import` 全部
  通过；两腿都构建出 43 个包后按「跳过 ≠ 通过」红在 `diesel_vision_frontend`——
  这是 PR #8 的已知口径，不是矩阵回归。
- `diesel_vision_frontend` 在 aarch64 上能否编译仍未验证（P2，它仍被跳过）；PR 事件
  下的 amd64 单腿行为也仍未被实跑观察（不能为了观察它改 base）。`fail-fast: false`
  与「两腿互不取消」已由上面两条腿并发启动、并发跑完证实。
- `README.md` 需求行变更待仓库 owner 追认；追认前该行不作为实现依据。

Source:

- issue #19 §背景 / §设计 1、2、3、4、6 / §分阶段落地 P0 / §风险与未决问题
- PR #8（`fix/integration-ci`，base `dev`，未合入）与「跳过 ≠ 通过」条目
- 本文件 2026-12-14「集成 CI 的失败口径统一」条目
