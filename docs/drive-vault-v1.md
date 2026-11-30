# Google Drive 加密备份 v1

此格式使用同一个 Google 账号、两端均可访问的 Drive `appDataFolder`。客户端默认使用兼容备份，显式开启加密后分别维护历史、增量账本和清理范围。上游 Android 1.2.5 仍能使用原有明文历史。桌面端的「从兼容备份导入」先恢复到本机，下次加密备份时才向加密库写入。

## 密钥和编码

- 首次建库使用系统安全随机源生成 32 字节主密钥。库编号是 HMAC-SHA256（密钥为主密钥，消息为 ASCII `plana.drive.v1/id`）结果的前 16 字节，以小写十六进制表示。
- 对主密钥使用 HKDF-SHA256 派生四个 32 字节子密钥，salt 为库编号解码后的 16 字节，info 分别为 UTF-8 `plana.drive.v1/name`、`plana.drive.v1/data`、`plana.drive.v1/manifest`、`plana.drive.v1/header`。
- 口令使用原样 UTF-8 字节，保留大小写、空格和 Unicode 码点。口令包装密钥采用 Argon2id v1.3，输出 32 字节，随机盐 16 字节。当前新库使用 19,456 KiB 内存、2 轮、1 路。读取端先验证头部不超过 16 KiB，并仅接受 12,288 到 65,536 KiB、1 到 4 轮、1 到 4 路，再按存储的参数派生。
- 恢复码含 20 字节安全随机数，界面以十六进制分组显示，输入时忽略大小写、连字符和空白。对这 20 字节使用上述 HKDF，info 为 `plana.drive.v1/recovery`，得到独立的恢复包装密钥。
- 各包装和数据对象使用 AES-256-GCM。字节布局依次为 ASCII `PVE1`、每次新生成的 12 字节 nonce、密文、16 字节认证标签。关联数据为紧凑 JSON 数组 `["plana.drive.v1",id,type,name]` 的 UTF-8 编码。所有 JSON 内的二进制值使用带填充的标准 Base64。

## 云端文件

| 文件 | 语义 |
| --- | --- |
| `evault.json` | JSON 密钥文件。Drive appProperties 中的 `vaultId` 标识对应的库。 |
| `eb_<id>_<毫秒>_<24位随机十六进制>.bin` | 用 manifest 子密钥加密的 v1 备份清单，关联数据类型为 `manifest`，name 为完整云端文件名。 |
| `ep_<id>_<token>` | 原始预览文件，用 data 子密钥加密，类型为 `preview`。 |
| `ev_<id>_<token>` | Vibe JSON，用 data 子密钥加密，类型为 `vibe`。 |

附件 token 是用 name 子密钥对完整逻辑文件名的 ASCII 字节计算的 HMAC-SHA256，以小写十六进制表示。逻辑文件名是 `p_<预览字节的SHA-256>` 或 `v_<桌面备份的规范化Vibe指纹>`。附件的关联数据 name 也是完整云端文件名。规范化 Vibe 指纹沿用 `drive_backup.dart` 中的 `_identifiedVibe` 和 `driveDigest`。原始指纹、灵感内容、Vibe 名称和条数只在加密载荷内传输。

云盘仍可看到文件类型前缀、密文大小、快照时间和同一库中的附件复用情况。已有兼容备份继续按原格式保存。桌面端分别维护两种历史及各自的清理范围。

密钥文件包含 `format="plana-drive-vault"`、整数 `version=1`、`id`、`password`、`recovery`、`auth`。password 对象包含 `kdf="argon2id"`、整数 `version=19`、`memoryKiB`、`iterations`、`lanes`、`salt`、`box`。password.box 和 recovery 各自封装同一把主密钥，关联数据 type 为 `wrap`，name 为 `password` 或 `recovery`。解锁时先检查字段和长度，再执行密钥派生，验证解出的主密钥所对应的库编号。

auth 使用 header 子密钥，对数组 `[id,recovery,kdf,version,memoryKiB,iterations,lanes,salt,box]` 的紧凑 JSON UTF-8 编码计算 HMAC-SHA256。最后七个元素来自 password 对象。口令修改使用 Drive 文件 ID 和条件更新，成功后继续使用原有附件。密钥文件可出现同名文件，有分歧时通过离线恢复文件选择对应库。

更新密钥文件时携带原 ETag 的 `If-Match`，并使用 `newRevision=false` 替换当前版本。遇到 HTTP 412 时重新获取最新密钥文件，让用户重新验证。[Google Drive 文件更新接口](https://developers.google.com/workspace/drive/api/reference/rest/v2/files/update)

## 离线恢复和互通检查

离线恢复文件仅包含 `format="plana-drive-recovery"`、`version=1`、`id` 和原来的 recovery 包装。用户另行保存恢复码。云端头部缺失时，客户端先验证指定库的现存加密清单，再恢复头部。忘记口令可以重新包装主密钥。主密钥或可用的旧包装及其解锁凭据已经泄露时，恢复保密性需要新主密钥和重新加密。

在两端运行 `tool/drive_vault_probe.dart generate FILE` 和 `check FILE`，交换产生的模拟文件。检查包括含中文的口令、稳定的附件名、解密、离线恢复、改口令和篡改检测。模拟文件自带测试恢复码，供互通测试使用。真实用户的恢复文件只含加密包装。
