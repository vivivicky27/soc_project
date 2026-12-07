# 使用 E2 RTL 的后量子加密聊天工具

这是一个 Java Swing 聊天演示。客户端使用 ML-KEM-768 为每条消息建立共享密钥，再用 AES-256-GCM 加密消息。ML-KEM 中的正向数论变换（NTT）和逆数论变换（INTT）都通过 Icarus Verilog 调用双向 E2 蝶形 RTL。TCP 中继和 SQLite 数据库支持离线消息投递。

## 快速开始

需要 Windows、PowerShell、带 `lib/src.zip` 的 **JDK 26.0.2.1**，以及 Icarus Verilog 的 `iverilog.exe` 和 `vvp.exe`。启动脚本会给所选 JDK 中的 SunJCE 实现打补丁，请使用指定版本。Java 依赖已放在 `lib/` 目录。

在仓库根目录编译 Java 应用和 RTL 仿真文件。

```powershell
.\run.ps1 build
```

另开一个终端启动 TCP 中继。

```powershell
.\run.ps1 server
```

看到 `Relay listening on 127.0.0.1:5000` 后，分别在两个终端启动 Alice 和 Bob 客户端。

```powershell
.\run.ps1 client Alice
```

```powershell
.\run.ps1 client Bob
```

脚本会从 `PATH` 或 `D:/iverilog/bin` 查找 Icarus Verilog。如果装在其他位置，可在构建时通过 `-Iverilog` 和 `-Vvp` 指定程序路径，通过 `-Jdk` 指定 JDK 安装目录。也可以在 VS Code 的 **Terminal → Run Task** 菜单中完成构建并启动服务端和客户端。

## 多台电脑联机

把电脑接入同一个局域网，在每台电脑上运行一次 `.\run.ps1 build`。在中继电脑上运行 `ipconfig`，找到正在使用的网卡的 IPv4 地址，再把下面的示例地址换成实际地址。

```powershell
.\run.ps1 server -BindAddress 192.168.1.23
```

在另外一台或两台电脑上启动 Alice 和 Bob。连接前，两个客户端的 **Host** 都填中继电脑的 IPv4 地址，**Port** 都填 `5000`。与中继同机的客户端也可以填写这个地址。如需换端口，可以在服务端命令中添加 `-ServerPort`，再让两个客户端填写相同的端口。单机演示时，直接运行 `.\run.ps1 server` 仍会监听 `127.0.0.1:5000`。

## 演示步骤

1. 在两个客户端分别选择 **Register**，填写不同的用户名和至少八个字符的密码，再点击 **Connect**。
2. 在 Alice 窗口点击 **Refresh Contacts**，选择 Bob 并发送消息，然后在 Bob 窗口回复。
3. 断开 Bob，让 Alice 再发一条消息。Bob 选择 **Login** 重新连接后，中继会投递排队的消息。
4. 点击 **Send Tampered Copy** 发送篡改副本，观察 Bob 如何拒绝认证标签无效的消息。

## ML-KEM 如何调用 E2

1. 打过补丁的 SunJCE 在每次执行 NTT 或 INTT 时调用 [`RtlNtt.java`](patch/com/sun/crypto/provider/RtlNtt.java)。Java 桥接程序启动 `vvp`，发送方向标志和 256 个系数。
2. [`mlkem_ntt_tb.sv`](rtl/mlkem_ntt_tb.sv) 负责七层变换的系数配对和旋转因子选择。在同一层内，testbench 每个仿真时钟周期提交一个蝶形请求。该层结果全部写回后，再开始下一层。
3. [`butterfly_e2_hy3281.sv`](rtl/butterfly_e2_hy3281.sv) 通过 `in_inverse` 选择正向或反向。两个方向共用一个乘法器和一个针对模数 3329 的 Barrett 约减电路。请求在第 `n` 个上升沿被接收，结果在第 `n + 3` 个上升沿有效。
4. testbench 将蝶形结果写回系数数组。整组变换完成后，仿真进程把 256 个结果返回给 Java。

| 变换 | 蝶形请求 | 归一化请求 | RTL 请求总数 |
|---|---:|---:|---:|
| 正向 NTT | 896 | 0 | **896** |
| 反向 INTT | 896 | 256 | **1,152** |

反向变换最后用 E2 的正向模式将每个系数乘以 3303 并对 3329 取模。没有反向蝶形需要两次正向调用，一次完整 INTT 共提交 2,048 个 RTL 请求。新版改用 E2 的反向模式，每个反向蝶形一次完成。应用的实际耗时还包括 `vvp` 启动和进程间通信。

E2 RTL 实现单次流水线蝶形。系数存储、旋转因子查表和七层调度由仿真 testbench 实现。Java 负责 ML-KEM 调用、HKDF、AES-GCM、TCP 通信和 SQLite 存储。[上游 E2 RTL 与实现结果](https://github.com/vivivicky27/soc_project/tree/rtl-hy3281)

## 验证

```powershell
.\run.ps1 test
```

该命令会重新构建应用和 RTL 仿真文件，并通过真实的 TCP 套接字和 SQLite 运行 JUnit 端到端回归。测试覆盖注册登录、并发双向收发、篡改消息拒绝，以及中继重启后的离线投递。

集成 E2 时，24 组正向 NTT 和 24 组反向 INTT 的结果均逐系数与 Python 参考模型一致，24 组正向再反向的往返测试也都恢复了原始输入。

## 目录结构

| 路径 | 用途 |
|---|---|
| [`src/main/java/messenger/`](src/main/java/messenger/) | Swing 客户端、TCP 中继、密码运算和消息存储 |
| [`patch/`](patch/) | 连接 Java 和 RTL 仿真器的桥接代码 |
| [`rtl/`](rtl/) | 双向 E2 蝶形、变换 testbench 和旧版正向蝶形 |
| [`src/test/java/messenger/`](src/test/java/messenger/) | JUnit 和端到端集成测试 |
| [`run.ps1`](run.ps1) | 构建、启动和测试入口 |

本地演示将加密的客户端身份文件保存在 `data/clients/`，将中继数据库保存在 `data/server/`。客户端首次使用联系人公钥时会记录其指纹。演示对端身份验证时，可以通过独立渠道核对双方显示的指纹。
