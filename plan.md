# 开发计划

## 任务列表

- [x] 写 `.repos` 骨架（先 pin 第三方上游包）
  - 已 pin Livox-SDK2 v1.3.1（commit `f5d9375f`）
  - 已 pin 海康 MVS SDK（私有仓 `ZQU-Foray/mvs-sdk`；commit `b55df46`，SDK 4.8.0.3，
    `decision.md` 2026-10-23 条目记的是首次 pin 的 `353b584`/V4.1.2.2，之后前进过两次）
  - 2026-11-12 补入 7 个上游 ROS 包 + `small_gicp`，commit 取自
    临时沙箱（原 `foray_sim_ws`，2026-11-12 已删除）里跑通过仿真链的那棵树（不是上游最新），依据见 `decision.md`
- [x] 本仓即构建根：`vcs import --input .repos .` 后 `scripts/colcon_build.sh`
  - 2026-11-12 起宿主直接用本仓 build/install，不再依赖临时沙箱（已于 2026-11-12 删除）
  - 实测：`scripts/colcon_build.sh` 38 个包通过（含 `camera_info_manager` 源码入账）；
    `ros2 launch diesel_simulation_bringup navigation_sim.launch.py` 起 link 正常，
    `accept.py ready` → `ready=PASS lidar_s=0.10 localization_s=0.94`
  - 未跑全量是因为宿主无 sudo，缺 `camera_info_manager`（`rmoss_cam` 需要），
    临时 `--packages-skip rmoss_cam rmoss_gz_cam`；补 `rosdep install` 后应恢复全量
- [x] 把当前 `diesel_navigation` fork 也作为 pin 项（M3）
  - 2026-12-06：与 `diesel_localization`/`diesel_decision`/`diesel_robots` 一并入账，
    自研仓全部 pin 到 dev 上已过 CI 的完整 SHA，见 `decision.md` 同日条目
- [ ] 搭集成 CI（按 `.repos` 拉全量 → 全量 build）
  - 2026-12-06 核查：原 `build-ros2` 作业不执行 `vcs import`，且 `src/` 被 `.gitignore`，
    CI 检出后无 `package.xml` ⇒ 作业恒跳过，却显示为绿（假绿）
  - 2026-12-06 已补 `.github/workflows/integration.yml` + `.github/ci/{import_repos,build}.sh`：
    自己 `vcs import` → rosdep → 漂移检查 → 全量 build，构不成就红；
    MVS 只有在**未拉取**时才降级为警告（已拉取但 HEAD≠pin 仍按漂移报错，默认构建走 stub）
  - 本机模拟检出实测（2026-12-14 之前口径）：43/44 包通过，`diesel_vision_frontend`
    因 CI 缺 ONNX Runtime C++ 头文件（pip 的 wheel 不带）被 `--packages-skip` 跳过；
    负向自检（注入编译错误）`BUILD_EXIT=2` 变红
  - 2026-12-06 CI 实跑（PR #8，run 47622411375，**改动前口径**）：`ros:humble` 容器内
    8m24s 绿；`src/` 45 个 `package.xml`、18/19 条 pin 导入成功（仅 MVS 降级警告）、
    构建 `43 packages finished`、产出复核 43/43。当时的绿建立在一个包被跳过的前提上，
    2026-12-14 起同样输入会判红
  - 2026-12-14 按审阅（review 6255933711）收口「跳过 ≠ 通过」：
    包发现失败 / 包集为空 / 有包被跳过，`build.sh` 一律 `exit 1`；
    `--list-expected` 与正式构建共用同一份推导且在 source ROS 之后执行；
    workflow 的产出复核显式判空（`0 -lt 0` 不再可能恒真）；见 `decision.md` 同日条目
  - 仍待办：`colcon test` 未启用（当前 pin 上测试未全绿），workflow 里留 TODO；
    `diesel_vision_frontend` 在 CI 里无法编译，集成作业因此**预期为红**，
    直到镜像预置 ONNX Runtime 或前端支持无 ONNX 时降级；
    `rmoss_gz_plugins` 的 `package.xml` 漏声明 ignition 依赖（上游缺陷，待上游修）
  - 2026-12-14 P0 双架构矩阵骨架（issue #19；分支 `feat/ci-matrix-arm64` 从
    `fix/integration-ci@ae8dd9c` 切出，PR base 暂指 `fix/integration-ci`，等 #8 合入后
    再 rebase 到 `dev`）：`amd64`(`ubuntu-22.04`) + `arm64`(`ubuntu-22.04-arm`) 矩阵、
    `fail-fast: false`、每条腿首步断言 `dpkg --print-architecture`、`concurrency`
    下移到 job 层并追加 `matrix.arch`；PR 只展开 amd64，push / workflow_dispatch
    展开两腿；决策见 `decision.md` 同日「双架构集成矩阵」条目
  - P0 首跑（2026-12-14，`workflow_dispatch` run `49295212987`，commit `99d3def`）：
    两条腿并发启动、作业名可区分；架构断言分别输出 amd64 / arm64；arm64 上
    ignition apt、全量 rosdep、`vcs import` 均通过；两腿各构建 43 包后按
    「跳过 ≠ 通过」红在 `diesel_vision_frontend`（#8 已知口径，非矩阵回归）
  - P0 仍未验证：`diesel_vision_frontend` 在 aarch64 上能否编译（仍被跳过，属 P2）；
    PR 事件只跑 amd64 的行为要等 base 为 `main`/`dev` 的 PR 才可见——本 PR base 是
    `fix/integration-ci`，`pull_request.branches` 按 base 过滤，PR #20 自身无检查
- [x] 集成 CI 的构建脚本与导入脚本（`.github/ci/`）
  - `import_repos.sh`：token 注入不落盘、submodule 校验到父仓记录的 pin、
    `.repos` 逐条断言落地、MVS 仅在未拉取时降级为警告
  - `build.sh`：断言包发现成功且非空 + 默认 `--packages-skip diesel_vision_frontend` +
    跳过集非空即写 step summary 并 `exit 1`（跳过 ≠ 通过）
- [x] 写一键脚本（拉取 / 构建；启动待装配根）
- [x] 命名门禁 `scripts/check_naming.sh`（Diesel 迁移，CI `naming` 作业）
  - 白名单逐条给理由：org 名、`foray_docs`、fork 后缀、战队文案/版权头、下位机两仓、
    门户仓、教学仓，以及 P4 改名前仍需引用的 `foray_localization`
  - 2026-11-12 实跑：11 个上位机仓全部「白名单外无旧命名残留」；
    首跑抓到 `scripts/build_livox_sdk2.sh` 的 `~/.cache/foray-build` 两处真残留并已修
  - 同日发现门禁本身是空壳（白名单赋值丢失 ⇒ `grep -Ev ""` 放行一切），已修复并加
    CI 负向自检；修复后逐仓复跑仍是 11 仓 exit 0，见 `decision.md` 2026-11-12 条目
- [ ] 打第一个整机 tag（M6）

## 当前 Agent State

LIVOX_SDK_PINNED + MVS_SDK_PINNED + UPSTREAM_PINNED

## Before Snapshot

commit hash:   6f0fd98
branch:        dev
modified files: `.repos`、`.gitignore`、`README.md`、`VERSIONS.md`、`decision.md`、`plan.md`、`tree.md`；新增 `third_party/COLCON_IGNORE` 与 `scripts/`
risk level:    L1

## 模糊点与待确认项

- 本仓接口尚未冻结，任务清单为**方向性**的，落地顺序以 `foray_docs/algorithm_structure.md` §9 演进阶段为准
- 依赖的自研仓尚未建齐，跨仓任务需等对方 `README.md` 明确接口后再启动
- Livox SDK2 开发机默认装到 `~/.cache/diesel-platform-prefix/livox-sdk2`；
  实机镜像固定 `/opt/diesel/livox-sdk2`（通过 `DIESEL_LIVOX_SDK2_PREFIX` 覆盖）
- 已删除的临时沙箱把 `small_gicp` 放在 `deps/`（本仓规范是 `third_party/`）；
  两者 commit 相同，漂移检查按 URL 比对，不把路径差异当漂移
- 自研仓 `diesel_localization` 已于 2026-12-06 入账（pin dev 头 `7f4d81a`），
  2026-11-12 条目里「留 M4」的待办已了结
- 海康 MVS SDK 开发机默认装到 `~/.cache/diesel-platform-prefix/mvs-sdk`；
  实机镜像固定 `/opt/diesel/mvs-sdk`（通过 `DIESEL_MVS_PREFIX` 覆盖）。
  传输层插件需从海康官方安装包补齐，`mvs-sdk` 仓内不含

## Vector Backend Status

Backend: Markdown
Status:  ready
Environment: 仓库内 Markdown 文档（无外部向量后端）
Index: 本仓 `README.md` / `tree.md` / `decision.md`
Initialization: 2026-02-19
Commit: （首次提交）

## Acceptance Criteria

- [x] `.repos` 可被 vcstool 解析，Livox SDK2 pin 到 v1.3.1 commit
- [x] `.repos` 可被 vcstool 解析，MVS SDK pin 到 V4.1.2.2 commit（私有仓需凭据）
- [x] 提供拉取 / 构建 / 环境脚本
- [x] `.repos` pin 住上游 ROS 包与 `small_gicp`（沙箱实测 commit）
- [x] `scripts/check_repos_drift.sh` 能识别 commit 漂移（负向自检：改一个 pin → exit 1）
- [x] `.repos` 全量可在干净目录 `vcs import` 拉通，漂移检查干净（2026-12-06：19 条 pin，
      0 未导入 / 0 未入账；此前自研仓写 7 位短 SHA，干净树会被判漂移）
- [ ] 本仓能独立 `colcon build`（无代码时跳过）
- [ ] CI 绿灯
- [ ] 每个新增模块带独立可执行测试

## 2026-11-14 自研仓入账（I8）

视觉前后端分家完成后，`.repos` 首次 pin 自研仓：`diesel_interfaces@752f8a4`、
`diesel_platform@58e617f`、`diesel_vision_frontend@ac11181`、`diesel_vision_backend@b97bed6`；
`VERSIONS.md` 自研仓表改为新仓名。其余自研仓仍待接口冻结后逐项加入。

（2026-12-06 后续：视觉契约冻结为 v1.0.0 后 `diesel_interfaces` 已前进到 `9235f49`，
见下一节与 `decision.md`。）

## 2026-12-06 依赖漂移收口（I9）

实测漂移：未导入 5 项、未入账 1 项（`diesel_localization`）。本轮：

- 新增 `diesel_localization@7f4d81a`、`diesel_navigation@66c2e5a`、`diesel_decision@490fde0`、
  `diesel_robots@3311fe5`；`diesel_platform` 由 `58e617f` 前进到 `403f408`
  （理由见 `decision.md` 2026-12-06 条目，§6.3 要求）
- 自研仓 pin 一律改成完整 40 位 SHA——短 SHA 会让干净工作区被判漂移
- `diesel_ml` 不入账（训练仓）；本地两个检出（`diesel_localization`、`image_common`）
  的 origin 由反代改回直连并对齐 pin
- 验证：干净目录 `vcs import` 全拉通 → 漂移检查「19 条 pin 无 commit 漂移
  （未导入 0 项，未入账 0 项）」；本工作区 `scripts/import_repos.sh` exit 0
- 视觉契约冻结（`diesel_interfaces` PR #6）后，`diesel_interfaces` 由 `752f8a4`（v0.1.0 草案）
  前进到 `9235f49`（v1.0.0 frozen，PR #6 合并后的 dev 头）；理由见 `decision.md` 2026-12-06
  「视觉契约冻结后推进 `.repos` pin」条目
