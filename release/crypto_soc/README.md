# PicoRV32 加密 SoC 最终交付

`crypto_soc_top` 将 RV32I CPU、AES-256-GCM 加密器、256 点 NTT/INTT 和共享的 512 × 45 SRAM 集成在同一颗 TSMC 16 nm 芯片中。顶层通过外部内存接口启动固件，CPU 通过 MMIO 配置加速器及读回 SRAM 中的记录。

## 交付文件

| 文件 | 内容 |
|---|---|
| [chip.gds.gz](artifacts/chip.gds.gz) | 含 dummy fill 的最终芯片 GDS |
| [module.gds.gz](artifacts/module.gds.gz) | 对应的模块级 GDS |
| [filled_cells.gds.gz](artifacts/filled_cells.gds.gz)、[filled_cells.def.gz](artifacts/filled_cells.def.gz) | Innovus 最终导出，GDS 保留加入 Calibre dummy fill 前的几何 |
| [filled_cells.v](artifacts/filled_cells.v)、[filled_cells_pg.v](artifacts/filled_cells_pg.v) | 布线后逻辑网表和电源网表 |
| [reports](reports/) | 原始签核的时序、DRC、天线、BOX LVS/ERC、连通性和固件回归记录 |
| [demo](demo/) | 单封消息验证源代码和运行入口 |
| [SHA256SUMS](SHA256SUMS) | 本交付包文件校验，校验命令从仓库根目录运行 |

```bash
sha256sum -c release/crypto_soc/SHA256SUMS
```

最终文件取自原始 `build/signoff_crypto_soc_refill/`。解压后的芯片 GDS、模块 GDS 和 DEF，以及两个 Verilog 网表，均与[原始签核校验值](artifacts/signoff-uncompressed.sha256)一致。课程 TSMC PDK、标准单元与 SRAM 的仿真库和 Calibre 规则库由 EDA 环境提供。

## 原始签核与全功能回归

在 100 MHz、TT 和 worst-RC 条件下，setup WNS 为 +7.330 ns，hold WNS 为 +0.002 ns，均为 0 条违规路径。[Setup 报告](reports/setup/crypto_soc_top_postRoute.summary.gz) · [Hold 报告](reports/hold/crypto_soc_top_postRoute_hold.summary.gz)

| 物理检查 | 原始签核结果 |
|---|---|
| [芯片 DRC](reports/chip/DRC.rep) | 2,299 项，0 违规 |
| [模块 DRC](reports/module/DRC.rep) | 2,120 项，0 违规 |
| [天线 DRC](reports/antenna/DRC.rep) | 48 项，0 违规 |
| [芯片 BOX LVS](reports/box_chip/lvs.rep) 与 [ERC](reports/box_chip/calibre_erc.sum) | 匹配，0 ERC 违规 |
| [模块 BOX LVS](reports/box_module/lvs.rep) 与 [ERC](reports/box_module/calibre_erc.sum) | 匹配，0 ERC 违规 |

原始固件在同一份布线后逻辑网表上通过了七组 AES-GCM 记录、八组 NTT/INTT 参考向量、正逆变换往返以及共享 SRAM 检查。[原始布线后日志](reports/firmware/post-route.log) · [完整实现报告](../../IMPLEMENTATION_RESULTS.md)

## 单封消息复验

这次 VCS 用发布包中的最终布线逻辑网表运行了一次 RV32I 固件。固件通过 MMIO 启动一笔 AES-256-GCM 加密，把一封 63 字节测试消息加密后从 SRAM 槽 1 读回全部 72 个字。Python 读取实际仿真记录，验证 GCM 认证标签并解密，恢复内容与输入逐字节一致。翻转标签的一个位后，软件拒绝解密。

本次固件从启动到测试完成共 5,380 周期。仿真用课程标准单元和 SRAM 的功能模型，VCS timing checks 关闭。物理时序和 Calibre 结果来自上面的原始签核报告。

[单封测试结果](demo/results/result.json) · [实际 SRAM 读回](demo/results/sram_words.hex) · [VCS 日志](demo/results/simulation.log) · [运行使用的固件](demo/results/firmware.hex)

从仓库根目录运行。需要 Python 3.9 或更新版本及 `cryptography`、RV32I 交叉工具链、VCS 和课程单元模型。自定义工具路径可以使用 `RISCV_PREFIX`、`CELL_VERILOG` 和 `SRAM_VERILOG`。

```bash
python3 release/crypto_soc/demo/run.py
```

脚本将固件、日志、SRAM 读回和测试结果写到新的 `build/soc-one-message-*/` 目录。可用 `--message` 替换默认消息，支持 1 到 256 字节的 UTF-8 文本。测试使用公开的固定测试密钥。
