# 软件基线：完整 NTT 和加密演示

本目录实现 proposal 的纯软件基线：

```text
接收方生成 ML-KEM 密钥对
        ↓
发送方用公钥封装，得到共享秘密和 KEM 密文
        ↓
接收方用私钥解封装，恢复相同的共享秘密
        ↓
双方分别用 HKDF-SHA256 派生 AES-256 密钥
        ↓
AES-GCM 加密 / 解密消息，并验证认证标签
```

ML-KEM 的正向 NTT 使用项目的 256 点调度，每次变换调用 896 次 butterfly。
`make demo` 使用 Python。仓库根目录的 `make cosim-e1-hy3281` 将正向
butterfly 交给 VCS，`make cosim-e2-hy3281` 将正向和逆向 butterfly 都交给 VCS。

## 运行

学校当前 Python 3.9 环境已具备所需依赖，无需联网或 VCS 许可证：

```bash
cd /home/yj3494/soc/project/software
make demo
make test
make check
```

以上分别运行默认演示、软件回归、回归加演示。命令不带行尾注释，兼容当前终端。

可以改变消息和参数：

```bash
python3 demo.py --message "hello FPGA" --parameter 512
python3 demo.py --message "你好，测试消息" --parameter 1024
```

成功时 JSON 输出中的三个字段均为 `true`：

- `shared_secret_match`：发送方和接收方共享秘密一致。
- `plaintext_match`：恢复的消息与原始字节完全一致。
- `tampered_tag_rejected`：改变 AES-GCM 标签后解密失败。

另外会显示消息、公开数据的长度以及实际正向 NTT / butterfly 调用数。
默认 ML-KEM-768 演示为 15 次正向 NTT、13440 次 butterfly；这包含密钥
生成、封装、解封装中的正向变换，不能与单次 NTT 的 896 次混淆。
演示使用系统随机数，不打印或保存私钥、共享秘密或 AES 密钥。

## 文件和实现分工

| 文件 | 内容 |
|---|---|
| `ntt.py` | 单次 butterfly、旋转因子表、完整正向 NTT、可替换 backend |
| `mlkem_adapter.py` | 用独立子类把自己的正向 NTT 接入 ML-KEM |
| `demo.py` | 共享密钥建立、HKDF、AES-GCM、篡改标签检查 |
| `tests/test_software.py` | NTT、参考实现对照、三种参数、端到端回归 |
| `vendor/` | 固定版本 kyber-py 1.2.0 原始代码和许可证 |
| `THIRD_PARTY.md` | 依赖来源、版本和 wheel 校验值 |
| `SOFTWARE_RESULTS.md` | 已执行的测试和结果 |

ML-KEM 的采样、哈希、NTT 域乘法、编码、封装和解封装复用 kyber-py。
纯软件和 E1 联合仿真也使用 kyber-py 的逆 NTT。HKDF 和 AES-GCM 使用
cryptography。项目通过对象级别的子类替换 NTT 后端，保留独立的参考实现。

## NTT 如何接到现有硬件接口

软件 `backend(a, b, zeta)` 的输入输出约定与现有 RTL 一致：

```python
t = b * zeta % 3329
u = (a + t) % 3329
v = (a - t) % 3329
```

三个输入和两个输出均为 0～3328 的普通整数，无 Montgomery 缩放。
每层选择一个或多个旋转因子，遍历 128 对系数，共 7 层、896 次调用。
ML-KEM 库可能产生带符号中间系数，adapter 会在 NTT 边界先对 3329 取模。
旋转因子由 17 的幂及 7 位反转顺序生成，不使用官方 C 代码中的 Montgomery 表。

`rtl_cosim.py` 将操作数送进 VCS，等待 `out_valid` 后取回结果。
E2 的 `in_inverse=1` 使用 `(a+b, zeta*(b-a)) mod 3329`。Python 按逆序取
旋转因子，调度 896 次逆向 butterfly，并在最后把系数乘以 `128⁻¹ mod 3329`。
可用 `make_mlkem(768, backend=forward, inverse_backend=inverse)` 接入双向后端。
默认 ML-KEM-768 联合仿真执行 15 次正向变换和 9 次逆向变换，包括解封装
内部的重封装检查。

## 验证范围

测试既对照未修改的第三方 NTT，也用独立的直接多项式求值公式检查 NTT。
对于 512、768、1024 参数，固定测试随机输入后，比较替换 NTT 前后的
密钥、共享秘密和封装密文，并验证改变 KEM 密文时的隐式拒绝行为。
端到端测试覆盖空消息、中文和二进制消息。

这些是课程功能验证，不是 NIST 认证或完整 ACVP 验证。kyber-py 定位为学习
实现，本项目用于课程演示；没有做生产安全、常数时间或性能保证。
纯软件基线无需 VCS 或布局布线工具。
