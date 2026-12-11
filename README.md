# diesel_ws

> **META** · owner 角色：架构

元仓：.repos 锁定 + 集成 CI + 一键拉取/构建/启动

**零业务代码。** 整机 tag = 可复现的「那一台能跑的车」。

---

## 快速开始

> 本仓处于**初始化状态**：Livox SDK2 与海康 MVS SDK 已在 `.repos` 中 pin，
> 自研仓待接口冻结后加入。
> 以下流程随 P0/P1 落地逐步可用。

```bash
# 1. 拉取本仓
git clone git@github.com:ZQU-Foray/diesel_ws.git
cd diesel_ws

# 2. 加载环境并拉取依赖（SDK 落在 third_party/，不进 src/）
#    顺带初始化上游包自带的 submodule（pb2025_sentry_nav 有 7 个，含 point_lio）
source scripts/env.sh
scripts/import_repos.sh

# 3. 构建 Livox SDK2（需要真实雷达驱动时）
scripts/build_livox_sdk2.sh

# 4. 安装海康 MVS SDK（需要真实相机驱动时）
#    官方安装包需自行从海康官网下载；--package 用于补齐传输层插件
scripts/install_mvs_sdk.sh --package /path/to/MVS_Linux_*.tar.gz

# 5. ROS 依赖安装（src/ 有自研仓后）
if [ -d src ]; then
  rosdep install -y -r --from-paths src --ignore-src --rosdistro humble
fi
#    宿主没有 sudo 时可用 DIESEL_SKIP_PACKAGES 跳过装不上系统依赖的包：
#    DIESEL_SKIP_PACKAGES="rmoss_gz_cam" scripts/colcon_build.sh

# 6. 构建：默认驱动 stub；实机加 DIESEL_LIVOX_SDK=ON
#    small_gicp 会自动装到 third_party_install/，供 small_gicp_relocalization 使用
scripts/colcon_build.sh
DIESEL_LIVOX_SDK=ON scripts/colcon_build.sh

# 7. 运行（仿真整链；diesel_simulation 是独立工作区，需单独构建并 source）
source /path/to/diesel_simulation/install/setup.bash
ros2 launch diesel_simulation_bringup navigation_sim.launch.py headless:=true
python3 /path/to/diesel_simulation/src/diesel_simulation_bringup/scripts/accept.py ready
```

实机 SDK 前缀：Livox `/opt/diesel/livox-sdk2`，MVS `/opt/diesel/mvs-sdk`：

```bash
DIESEL_LIVOX_SDK2_PREFIX=/opt/diesel/livox-sdk2 source scripts/env.sh
DIESEL_MVS_PREFIX=/opt/diesel/mvs-sdk source scripts/env.sh
```

## 依赖

| 类型 | 依赖 |
|---|---|
| **自研仓** | `diesel_interfaces` · `diesel_platform` · `diesel_vision_frontend` · `diesel_vision_backend`（均已 pin dev commit，其余仓待接口冻结后逐项加入） |
| **第三方** | vcstool · colcon · rosdep · Livox-SDK2（v1.3.1，pin commit）· MVS SDK（4.8.0.3，私有仓 pin commit） |
| **上游 ROS 包** | `pb2025_sentry_nav` · `pb2025_robot_description` · `rmoss_core` · `rmoss_gazebo` · `rmoss_gz_resources` · `rmoss_interfaces` · `sdformat_tools` · `small_gicp` · `image_common`（均 pin commit，清单见 `.repos`） |

## 接口

| 产出 | 内容 |
|---|---|
| `.repos` | 全部依赖清单，**pin commit** |
| `VERSIONS.md` | 当前整机 tag 包含的各仓 commit |
| 集成 CI | 按 `.repos` 拉全量 → 全量 build（`integration.yml`；集成测试待启用） |
| 一键脚本 | 拉取 / 构建 / 启动 |

## 版本锁定：三层机制



| 层 | 机制 |

|---|---|

| 仓级 | 语义化版本 + tag（接口仓尤其严格） |

| 引用级 | 本仓 `.repos` **pin commit**（**不用分支**，不用「大概最新」） |

| 整机级 | **本仓 meta tag**，如 `sentry-2026-regional-v1.0.0` |



## 为什么用 vcstool 而不是 git submodule



| 方案 | 评价 |

|---|---|

| `git submodule` | 原生，但操作繁琐易错（子模块未初始化是新人第一大坑） |

| **`vcstool` + `.repos`** ✅ | SMBU 与 RMOSS 生态均采用；对新手友好；一文件描述全部依赖 |



## 纪律



- **零业务代码**——本仓不出现任何算法实现

- `.repos` 变更**必须说明换版本理由**（评审追加要求）

- 排障第一步：**确认场上跑的是哪个整机 tag**



## 当前阶段



M1 已推进到视觉前后端契约（`diesel_interfaces` `protocol/vision.yaml` 草案 v0.1.0）；
`.repos` pin 了两个厂商 SDK、7 个上游 ROS 包 + `small_gicp`，以及四个自研仓
（`diesel_interfaces`/`diesel_platform`/`diesel_vision_frontend`/`diesel_vision_backend`）。
其余自研仓仍待接口冻结后逐项加入。
`scripts/check_repos_drift.sh <workspace>` 用来确认某个工作区没有跑偏。

见 `foray_docs/repository_structure.md` §8 迁移路径。

## 上下游

| 方向 | 对象 |
|---|---|
| **上游**（本仓依赖谁） | 全组织所有仓（以 pin commit 引用） |
| **下游**（谁依赖本仓） | 无（顶层） |

## 参考

- [算法结构](https://github.com/ZQU-Foray/foray_docs/blob/main/algorithm_structure.md)
- [仓库结构](https://github.com/ZQU-Foray/foray_docs/blob/main/repository_structure.md)
- [组织贡献指南](https://github.com/ZQU-Foray/.github/blob/main/CONTRIBUTING.md)
