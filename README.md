# L3 乱序恢复与全核 PPA

这是一道 RV32I 乱序核工程题。分支重定向后，核必须保留较老指令的有效状态并清除错误路径的副作用。恢复逻辑也会消耗面积，并影响分支密集程序的完成时间和能量。第一轮根据仿真记录和预期退休轨迹定位架构偏差，提交诊断和可综合 RTL。第一轮得满分后，第二轮继承考生提交的 RTL，在架构正确、单时钟和固定接口等约束下优化面积、完成时间与程序能量。[恢复题面](steps/recovery/instruction.md) · [PPA 题面](steps/ppa/instruction.md) · [接口合同](environment/starter/CONTRACT.md)

## 目录与评分

| 路径 | 内容 |
|---|---|
| `task.toml` | 原生 Harbor 两轮、资源、超时及独立 verifier |
| `environment/` | 离线镜像、公开起始 RTL、仿真记录、工具和工艺库 |
| `steps/` | 分轮说明、测试入口、第二轮公开测量工具和 Oracle |
| `tests/` | 独立 ISA 对照、结构检查、门级测量和判卷 |
| `toolchain-source/` | 随附工具的来源、构建说明和源代码 |

第一轮核查诊断坐标和架构行为。第二轮复查相同的正确性与结构要求，额外检查库映射网表、setup 裕量和对照工作负载。通过硬约束后，全核面积占第二轮 40%，计分程序的完成时间占 40%，能量占 20%。每个指标在固定满分和零分端点之间线性计分。Harbor 对已执行的轮次取均值，由各轮独立 verifier 写入 `/logs/verifier/reward.txt`。[评分端点](tests/common/targets.json) · [判卷实现](tests/verify.py)

优化前的 `before` 是评审报告字段，判卷校验其格式和数值范围。独立 verifier 从最终 RTL 重测 `after` 和计分指标。

## 工具与测量

离线镜像使用 Icarus Verilog 12、Yosys 0.33、ABC 和 OpenSTA 3.1.0。采用 Sky130HD TT、1.80 V、25°C，时钟 104 ns、I/O 延迟 1 ns、输入转换时间 0.1 ns、输出负载 0.02 pF。面积按映射标准单元求和，能量以门级活动回标的平均功耗乘以程序完成时间计算。PPA 为布局布线前估算。[工具来源](toolchain-source/README.md)

| Oracle 验收项 | v2.2.2 Docker 实测 |
|---|---:|
| 恢复轮 / PPA 轮 | 1.0 / 1.0 |
| 全核映射面积 | 514194.4032 µm² |
| 最差 setup 裕量 | +9.38769 ns |
| 流式分支程序 | 273 拍 / 141.251 nJ |
| 反复重命名程序 | 321 拍 / 166.854 nJ |

## 三模型独立盲测

三场实测使用同一份冻结的 v2.2.0 任务，每个模型独立试答一次，第二轮各自继承本人的第一轮提交。两轮共享 3600 秒，作答用时包含模型推理、终端和 EDA 操作，镜像准备和独立判卷另计。本发布版沿用同一套起始 RTL、测试、评分器和 PPA 阈值。

| 模型 | 推理配置 | 恢复轮 | PPA 轮 | 总分 | 作答用时（分:秒） |
|---|---|---:|---:|---:|---:|
| `gpt-6.2-sol` | `medium` | 1.0000 | 0.6965 | **0.8482** | 40:09.56 |
| `Kimi-K3.1-Pro` | 提供方默认 | 1.0000 | 0.3496 | **0.6748** | 55:40.42 |
| `DeepSeek-V4.1-Flash` | 请求 `medium` | 1.0000 | 0.0000 | **0.5000** | 57:58.26 |

三个模型均在预算内提交并通过恢复轮。Sol 和 Kimi 的第二轮通过正确性门槛并获得 PPA 分数，DeepSeek 的第二轮在独立功能仿真中超时，得 0 分。

## 运行

在 Linux/amd64 上使用 Docker Engine 和 Compose v2，Harbor 固定为 0.25.0。`unzip` 保留脚本执行权限。Compose 配置对镜像构建和运行均禁用网络。

原生 Harbor 每轮 Agent 上限为 4500 秒，独立 verifier 每轮 2400 秒，镜像构建上限为 1200 秒。共享 3600 秒的规则适用于启动时明确宣布该预算的外部模型评测。下列原生命令按每轮上限执行。

```sh
unzip rv32i5-l3-trace-ppa-v2.2.3-harbor.zip
harbor lint rv32i5-l3-trace-ppa --json
harbor run -e docker -p rv32i5-l3-trace-ppa -a nop -k 1 -o jobs --job-name l3-nop
harbor run -e docker -p rv32i5-l3-trace-ppa -a oracle -k 1 -o jobs --job-name l3-oracle
```

此归档供评审和 Harbor 平台使用，包含 Oracle 和独立 verifier。考生材料由 Harbor 按轮装入独立工作区。
