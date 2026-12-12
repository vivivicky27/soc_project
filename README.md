# NTT butterfly ASIC 与软件演示

## 软件入口

已将跑通的软件基线放入 `software/`，包括完整 256 点正向 NTT、ML-KEM、
HKDF 和 AES-GCM 加密解密演示，以及参考实现、原始许可证和软件测试。

在 project 目录直接运行（命令不带行尾注释，兼容当前终端）：

```bash
cd /home/yj3494/soc/project
make demo
make test
```

`make demo` 运行纯软件演示，`make test` 运行五项软件回归；也可分别使用
`make software-demo`、`make software-test`。`make software-check` 会运行
单次 butterfly golden model 测试、完整软件测试和演示。

自定义消息：

```bash
python3 software/demo.py --message "hello NTT" --parameter 768
```

`make demo` 使用 Python butterfly。E1 和 E2 的 VCS 联合仿真入口见下文。
详细实现和范围见 [software/README.md](software/README.md)。
RTL 测试继续使用 `make sim`、`make sim-golden`，综合使用 `make synth`。

## 硬件基础版

本版只实现一次 CT butterfly，模数为 3329：

```text
t = (b * zeta) mod 3329
u = (a + t) mod 3329
v = (a - t) mod 3329
```

例如 a=10、b=4、zeta=3 时，u=22、v=3327。

## 接口和时序

- `a`、`b`、`zeta`：12 位无符号输入，调用方保证范围为 0～3328。
- 使用普通整数模表示，不使用 Montgomery 或 K-reduction 缩放。
- `rst_n`：低有效异步复位，清零输出和 `out_valid`。
- `in_valid=1` 时，每个时钟上升沿采样一组输入；该沿之后，输出寄存器和 `out_valid` 更新。
- 输入在一个周期内经过组合计算，在下一个上升沿输出；没有额外输入寄存级。
- 连续每拍都可以输入；没有 `ready` 或输出反压，下游必须能接收每个有效结果。
- `in_valid=0` 时，`out_valid` 清零，`u/v` 保持上次值。

## 仿真

在 project 目录运行 `make sim`，需要环境中配置好 VCS 和许可证。
测试包含示例、边界组合、10000 次随机事务、连续输入、空拍和运行中复位。
日志在 `build/compile.log` 和 `build/simulation.log`。

## Python golden model

`model/golden_model.py` 是独立于 RTL 的数学参考模型，只计算单次正向
butterfly，不模拟时钟或流水线，也尚未实现完整 256 点 NTT。
输入要求与 RTL 相同：普通整数表示、范围 0～3328；越界会报错。
Python 的取模会自动把负数转换为非负余数。

在 project 目录运行（仅使用 Python 标准库，需要 Python 3.9 或更新版本）：

```bash
# 计算一次，输出 u=22, v=3327
python3 model/golden_model.py calc 10 4 3

# 检查已知答案、非法输入、模运算恒等式和随机向量可复现性
make model-test

# 生成 10065 行测试向量：一个示例、64 个边界组合、10000 个随机输入
make vectors

# 使用 Python 生成的答案检查真实 RTL；需要 VCS 和许可证
make sim-golden
```

测试向量在 `build/butterfly_vectors.txt`，每行是十进制的 `a b zeta u v`，
没有表头。固定默认随机种子为 1，也可以指定：

```bash
python3 model/golden_model.py vectors build/custom.txt --count 500 --seed 42
```

其他 Python 程序可以用 `from model.golden_model import butterfly` 导入
（从 project 目录运行），然后调用 `u, v = butterfly(10, 4, 3)`。
`make model-test` 通过只表示 Python 模型自身检查通过；RTL 的正确性仍须
由 `make sim` 和 `make sim-golden` 实际仿真确认。

## 基础版 ASIC 综合

`synth/run.tcl` 使用 Synopsys Design Compiler，把 RTL 映射到课程实验的
TSMC 16 nm 标准单元库（TT、0.8 V、25°C）。这是逻辑综合，不需要创建
课程 lab3 的物理设计库，也不会改动其他实验的文件。

`synth/constraints.sdc` 指定 10 ns 时钟（100 MHz）、0.1 ns 时钟不确定性、
输入/输出最大延迟 2 ns、最小延迟 0.5 ns，以及 0.005 pF 输出负载。
这些是初始接口假设，后续系统集成时需要确认。异步复位路径排除在本次时序检查外，
系统必须保证复位同步释放；本次不包含复位 recovery/removal 签核。

```bash
make synth     # 综合、展开算术子模块、修复短路径 hold、导出报告和网表
make sim-gate  # 用 Python 向量验证综合后的标准单元网表
```

`sim-gate` 使用课程库的 Verilog 功能模型，关闭时序检查、没有 SDF 回标；
用于检查网表计算功能，不证明真实布线延迟满足时序。

主要输出（全部位于 build，make clean 会删除）：

| 文件 | 用途 |
|---|---|
| `build/synth/reports/area.rpt` | 标准单元面积与数量，不是芯片总面积 |
| `build/synth/reports/timing_setup.rpt` | 最慢路径与 setup 裕量 |
| `build/synth/reports/timing_hold.rpt` | 最短路径与 hold 裕量 |
| `build/synth/reports/constraints.rpt` | 尚未满足的约束 |
| `build/synth/reports/check_design.rpt` | 电路连接检查 |
| `build/synth/reports/check_timing.rpt` | 时序约束完整性检查 |
| `build/synth/reports/qor.rpt` | 面积和时序汇总 |
| `build/synth/netlist/ntt_butterfly_mapped.v` | 标准单元门级网表 |
| `build/synth/netlist/ntt_butterfly.ddc` | Design Compiler 数据库 |
| `build/synth/netlist/ntt_butterfly.sdc` | 导出的时序约束 |
| `build/simulation_gate.log` | 门级功能仿真结果 |

默认库位置沿用 lab3；如环境不同，可通过 `BUTTERFLY_TARGET_DB` 指定 .db，
通过 `CELL_VERILOG` 指定相匹配的标准单元 Verilog 模型。
目前使用理想时钟和 ZeroWireload，不包含布线寄生参数；满足本次 100 MHz
约束仅是综合阶段结论，仍需在布局布线后、多工艺角下重新验证。

## 本版范围

模乘直接使用常数 `% 3329`，用于建立可验证的基础 RTL。
基础 RTL 使用上述算术结构，E1/E2 的流水线和专用模约减见下节。
布线后结果见[物理验证交付](physical/verification/)。
本模块不包含完整 NTT 的存储、旋转因子表和调度；这些仍由外部软件负责。

## E0, E1, and E2 RTL variants (hy3281)

The independent `butterfly_e0_hy3281` and `butterfly_e1_hy3281` modules are in
`rtl/`. Both accept a valid input on every clock and keep `in_ready` high.
E0 produces its registered result on the accepting edge. E1 produces its result
three rising edges after the accepting edge and can sustain one result per cycle.

Run their VCS testbenches with `make sim-hy3281`, or run
`make sim-e0-hy3281` and `make sim-e1-hy3281` individually. Outputs are under
`build/e0_hy3281/` and `build/e1_hy3281/`.

E2 adds an `in_inverse` input, sampled with each valid request. Tie it low for
forward-only clients. Forward mode computes `t = b*zeta mod 3329` followed
by `(a+t, a-t) mod 3329`. Inverse mode computes `(a+b, zeta*(b-a)) mod 3329`.
Both directions share the multiplier and the fixed-modulus Barrett reducer.
Results are valid three rising edges after acceptance, with an initiation
interval of one cycle. `make sim-e2-hy3281` checks mixed-direction requests
including back-to-back calls and bubbles.

### Running on the course ECS host

```sh
make sim-hy3281 software-check
make cosim-e1-hy3281 cosim-e2-hy3281
make synth-hy3281
make route-e0-hy3281 route-e1-hy3281 route-e2-hy3281
python3 physical/signoff.py drc build/physical_e0 butterfly_e0_hy3281
python3 physical/signoff.py lvs build/physical_e0 butterfly_e0_hy3281
```

Co-simulation starts one VCS process per run and sends each butterfly request
to RTL. E1 offloads the forward NTT. E2 checks all 256 coefficients in each
forward or inverse test vector and offloads both transforms during the
ML-KEM/AES-GCM demo. Python performs inverse normalization. Wall time
includes simulator and pipe overhead.
The request/response driver issues one request at a time. The separate VCS
testbenches exercise back-to-back inputs.

### SRAM ciphertext storage

![E2 and four-slot SRAM system diagram](docs/e2_sram_system_cn.png)

`butterfly_sram_top` combines bidirectional E2 with a four-slot ciphertext
controller and one TSMC 16 nm `512 × 45` single-port SRAM hard macro. Each
slot occupies 72 words of 32 bits. A record contains a four-byte ciphertext
length, 12-byte nonce, AES-GCM ciphertext and tag, and zero padding. The host
keeps the KEM ciphertext and HKDF salt indexed by slot, and holds the private
key. Starting a write invalidates that slot until the last word is accepted.

```sh
make cosim-sram   # VCS with the course SRAM model
make route-sram   # Design Compiler and Innovus on the ECS host
```

The demo writes all four records before it reads them back. It checks an empty
message, text, UTF-8, and a 256-byte binary message, then rewrites one slot
with a changed authentication tag and checks that the other slots still
decrypt. The RTL request is captured on one rising edge, and `mem_rsp` and
the corresponding status or read data are valid after the next rising edge.
The physical build imports the SRAM LEF and TT Liberty view and combines the
SRAM and standard-cell GDS views at stream-out.
The [routed SRAM delivery](physical/verification/E2_SRAM/) contains the DEF,
netlists, timing reports and verification summary. `ECS03_GDS.txt` records
the GDS location and SHA-256 checksum.

### 256-point NTT/INTT accelerator

`ntt_accelerator` runs a full 256-coefficient ML-KEM transform after one
start command. A controller schedules the seven stages, reads rotation
factors from a ROM, and sends each butterfly operation to the existing
bidirectional E2. For INTT, it also uses E2 to multiply every coefficient by
`3303` modulo 3329.

The existing 512 × 45 single-port SRAM holds four ciphertext records and one
polynomial. Each ciphertext slot uses words 0–71. Its words 96–127 hold
coefficient pairs in the low 24 bits. The controller reads two packed words,
issues two butterfly requests on successive cycles, then writes both
result words back.

1. With `coef_ready` high, issue one `coef_req` per word. Load all 128 words
   before starting. Word `i` holds coefficient `2*i` in bits 11–0 and
   coefficient `2*i+1` in bits 23–12.
2. Set `ntt_inverse` to zero for NTT or one for INTT and pulse `ntt_start`
   for one cycle while idle. The engine owns the SRAM while `ntt_busy` is high.
3. Wait for the one-cycle `ntt_done` pulse and read the 128 result words. A
   coefficient transfer accepted at a rising edge produces `coef_rsp`
   after that edge, with `coef_rdata` for reads. An out-of-range write
   returns `coef_error` and preserves the destination word.

The ciphertext interface retains its existing response timing. A ciphertext
request during a transform, on its start edge, or concurrent with an accepted
coefficient transfer returns `mem_error`. Load all coefficient words again
after a reset or an interrupted transform.

```sh
make sim-ntt-accelerator       # RTL with the course SRAM model
make sim-gate-ntt-accelerator  # synthesized standard-cell netlist
make route-ntt-accelerator     # Innovus with the SRAM hard macro
```

The VCS testbench checks eight independent Python reference transforms,
a forward/inverse round trip, and shared SRAM behavior. It measures **4,480
cycles for NTT** and **5,504 for INTT** from the accepted start edge to the
done edge. At 100 MHz these are 44.80 µs and 55.04 µs, excluding host
coefficient transfers.

### AES-256-GCM message encryption

`message_crypto_top` combines the NTT accelerator, four ciphertext slots,
an iterative AES-256 engine, and a GHASH multiplier. It encrypts 0–256
plaintext bytes and writes the authenticated record to the existing SRAM.
The host provides the AES key and nonce. The demo derives the AES key
through ML-KEM and HKDF.

1. With `enc_cfg_ready` high, write eight key words to indices 0–7 and
   three nonce words to indices 8–10, most significant word first.
   Reload nonce words for each operation and use each nonce once per key.
2. With NTT and encryption idle, set `enc_slot` and `enc_length` and
   pulse `enc_start`. Send each plaintext word with `enc_data_valid` when
   `enc_data_ready` is high. The first byte is in bits 31–24. The controller
   ignores unused bytes in the final word.
3. After `enc_done` with `enc_error` low, read the record through `mem_*`.
   Each 288-byte record starts with the four-byte little-endian length
   of ciphertext plus tag, then the 12-byte nonce, ciphertext, 16-byte
   tag, and zero padding. The AAD is the demo string and one slot byte.

Incoming ciphertext slot requests return `mem_error` during encryption.
Coefficient transfers wait for `coef_ready`. The top accepts NTT starts
while encryption is idle. A valid encryption start takes priority when
both start signals arrive on the same edge.

```sh
make sim-aes-gcm              # Known answers and streamed core vectors
make sim-message-crypto       # Full records with the course SRAM model
make sim-gate-message-crypto  # Standard-cell netlist with the SRAM model
make route-message-crypto     # Initial Innovus layout and timing
```

Synthesis reports are under `build/synth_e{0,1,2}/reports/`. The Innovus
targets use the same SDC and floorplan for all three variants. Each physical
build directory holds its routed database, DEF, netlist, GDS, setup and hold
reports, and Innovus DRC and connectivity reports. The two Calibre commands
can be repeated for E1 and E2. Inspect the rule counts and LVS comparison in
`DRC.rep` and `lvs.rep` before reporting signoff.

The [final E0/E1/E2 comparison](IMPLEMENTATION_RESULTS.md#final-e0-e1-and-e2-comparison)
and [SRAM extension result](IMPLEMENTATION_RESULTS.md#extension-result--e2-with-sram-ciphertext-storage)
record the completed ECS runs. On a busy ECS host, run the Innovus variants
serially. The successful
E0/E2 runs used one Innovus worker, single-threaded compression
(`PIGZ=-p1`), two pinned CPUs and a 128 MiB hard stack limit.
`make route-e1-recovery-hy3281` runs E1's low-memory placement fallback and
uses `build/physical_e1_recovery/`. Pass that directory to the signoff script
for the recovery layout.

## PicoRV32 加密 SoC

[最终交付包与单封消息验证](release/crypto_soc/README.md)包含芯片及模块 GDS、匹配网表、签核报告和复现命令。

`crypto_soc_top` 将实验用 PicoRV32 与 `message_crypto_top` 接在同一个
100 MHz 时钟域。CPU 使用 RV32I，从 `0x0000_0000` 取第一条指令。
AES-GCM 的四个密文槽和 NTT 系数共用一颗 `512 × 45` SRAM。
启动程序、栈及普通数据由外部内存提供。测试平台用 64 KiB RAM 模拟外部内存，
并用 `0x8000_0000` 邮箱接收测试结果。

外部目标在 `ext_mem_valid && ext_mem_ready` 的上升沿完成传输。等待期间
SoC 保持地址、指令标志和写选通稳定，写入时也保持数据稳定。
`ext_mem_wstrb` 的四位各选通一个小端字节，为零时表示读。
外部目标在完成读传输的同一拍提供 `ext_mem_rdata`。
系统在时钟域内释放低有效复位 `rst_n`。

### 加速器寄存器

下表偏移以 `0x4000_0000` 为基地址，软件使用 32 位访问。保留偏移、
部分字节写入及被拒绝的命令均完成本次总线事务并置位状态寄存器的 bit 6，
失败的读取返回零。

| 偏移 | 访问 | 用途 |
|---|---|---|
| `0x000` | R/W1C | bit 0 AES 忙，bit 1 AES 完成，bit 2 AES 失败，bit 3 AES 可收数据，bit 4 NTT 忙，bit 5 NTT 完成，bit 6 MMIO 错误。向 bit 1、2、5、6 写一清除对应标志。 |
| `0x004` | W | 启动 AES-GCM。`[10:9]` 为槽号，`[8:0]` 为长度（0–256 字节），其余位写零。 |
| `0x008` | W | 写入明文，首字节在 `[31:24]`。当加密操作仍需要输入时，写入会等待 AES 就绪。 |
| `0x00c` | W | 写 `0` 启动正向 NTT，写 `1` 启动 INTT。 |
| `0x040`–`0x068` | W | 依次写入 8 个密钥字、3 个 nonce 字，均按最高有效字优先。 |
| `0x200`–`0x3fc` | R/W | 128 个 NTT 系数字。每字按 `[11:0]`、`[23:12]` 存放两个系数，`[31:24]` 写零。 |
| `0x800 + 0x200 × 槽号 + 4 × 字号` | R/W | 4 个密文记录槽，每槽字 `0`–`71`。从字 `0` 开始顺序写满后才可读。 |

两个引擎均空闲时可启动一个操作。加速器忙时，系数和密文窗口访问会返回 MMIO
错误。启动操作清除对应完成标志，AES 启动也清除旧错误标志。每次加密需重写
三个 nonce 字，并为同一密钥使用唯一 nonce。复位后软件须重写加密配置和系数，
并重新生成或写入密文记录。

```sh
make sim-crypto-soc
make synth-crypto-soc
make sim-gate-crypto-soc
make route-crypto-soc
make sim-routed-crypto-soc
make signoff-crypto-soc
```

固件由 RV32I 交叉编译器生成，可用 `RISCV_PREFIX` 指定工具链前缀。
门级和布线后功能仿真使用同一固件以及课程标准单元和 SRAM 模型。
仿真输出在 `build/sim_crypto_soc`、`build/sim_gate_crypto_soc` 和
`build/sim_routed_crypto_soc`，综合和布线输出分别在 `build/synth_crypto_soc`
和 `build/physical_crypto_soc`。Calibre 流程把填充后的版图和验证报告写入
`build/signoff_crypto_soc`。重跑时用 `CRYPTO_SOC_SIGNOFF_DIR` 指定新的输出目录。
现有填充版图可直接交给 `physical/verification/flow/signoff_crypto_soc.py --filled`
核验。门级复现时用 `CRYPTO_SOC_ROUTED` 指向该版图导出的 `filled_cells.v`，并用
`CRYPTO_SOC_SIM_ROUTED_DIR` 指定仿真输出目录。
