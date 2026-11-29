# Turbo AI Chat 设备操作指南

供拿到仓库链接后协助操作设备的 AI 助手使用。先确认用户希望完成的任务，从对应章节开始。已经安装 App 的设备可以直接查模型或 API。

| 目标 | 从这里开始 |
| --- | --- |
| 确认连接和已装版本 | [识别设备](#识别设备) |
| 下载、签名或升级 App | [下载与安装](#下载与安装) |
| 了解 App 的常用入口 | [在 App 中操作](#在-app-中操作) |
| 给断网设备添加模型 | [准备与导入模型](#准备与导入模型) |
| 从电脑、设备或其他程序调用 | [调用 API](#调用-api) |
| 判断结果或处理错误 | [验收和排查](#验收和排查) |

## 识别设备

先运行 `hdc list targets`。用户指定了设备时，后续命令都通过 `hdc -t DEVICE_ID` 指定它。下文的 `DEVICE_ID`、文件名、端口和模型 ID 均按当前设备替换。仅有 USB 或网络调试连接，并不表示设备当前空闲。

用 `hdc -t DEVICE_ID shell bm dump -n com.torry.turbochat` 核对是否已安装及其版本。当前包名是 `com.torry.turbochat`，入口为 `EntryAbility`。只要现有版本支持目标功能，就可以直接使用。用户要求切到 App 时运行：

```sh
hdc -t DEVICE_ID shell aa start -a EntryAbility -b com.torry.turbochat
```

## 下载与安装

- 从当前仓库的 [GitHub Releases](https://github.com/Torry2022/turbo-ai-chat-harmonyos/releases/latest) 查询最新正式版本。自动化可使用 GitHub 的 [`GET /repos/{owner}/{repo}/releases/latest`](https://docs.github.com/en/rest/releases/releases#get-the-latest-release)。在返回的 `assets` 中，用 `browser_download_url` 下载唯一匹配的 `turbo-ai-chat-harmonyos-<tag>-unsigned.hap` 与同一 Release 的 `SHA256SUMS`。GitHub 自动生成的源码压缩包只是源码。若用户指定了版本，查询对应 tag 的 Release。
- 将未签名 HAP 的 SHA-256 和清单中同名文件的值比对。PowerShell 可用 `Get-FileHash -Algorithm SHA256`。核对版本、包名和目标设备后再签名。
- 使用 DevEco SDK 的 [`hap-sign-tool sign-app`](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/ide-hmos-command-line-building-app/) 对下载的 HAP 签名，输出到另一个文件。需要本机已有的密钥库、密钥别名、应用证书和签名 Profile。调试 Profile 须匹配包名，包含目标设备。可复用 DevEco 已配置的签名材料。缺少材料时请用户在 DevEco 完成签名配置。签名密码和 API Key 由本机安全输入或读取，避免写进聊天、文档和日志。以下命令使用 Bash 环境变量。Windows PowerShell 的变量语法为 `$env:变量名`。

  ```sh
  java -jar "$HAP_SIGN_TOOL" sign-app -mode localSign \
    -keyAlias "$HAP_KEY_ALIAS" -signAlg SHA256withECDSA \
    -keystoreFile "$HAP_KEYSTORE" -keystorePwd "$HAP_KEYSTORE_PASSWORD" \
    -keyPwd "$HAP_KEY_PASSWORD" -appCertFile "$HAP_CERT" -profileFile "$HAP_PROFILE" \
    -inFile "$HAP_UNSIGNED" -outFile ./turbo-ai-chat-signed.hap
  ```

- 用下面的命令安装。覆盖升级须沿用设备上已安装版本的包名及兼容的签名身份。遇到签名冲突，保留原 App 和数据，并报告错误原因。

```sh
hdc -t DEVICE_ID install -r ./turbo-ai-chat-signed.hap
hdc -t DEVICE_ID shell bm dump -n com.torry.turbochat
```

安装成功后用包管理器回读版本。接口与设备菜单可能随版本变化，优先参照该 Release 对应的 README 和 App 实际界面。覆盖安装和启动是两个动作，按用户要求分别执行。

## 在 App 中操作

- 在「模型」页选择对话、决策、向量或重排。对应模型出现在列表后，还需选中并点击「加载当前模型」。切换分类不会释放已经加载的其他模型。运行配置的修改按界面提示在下次加载或重新加载后生效。
- 对话模型加载后，在「聊天」页开始文本对话。有图片能力的模型支持选图提问。决策模型可以从模型页点「进入决策」试用。
- 「API 服务」页顶部的「接口文档」可查请求格式和示例。「调用说明」会列出各类模型的准备要求。应用资源和设备状态可在「监控」查看。
- 手机点左上角 App 图标，选择「关于」。平板宽屏从侧栏进入「设置」，在底部选择「关于」。有桌面标题栏时，从「帮助」打开同一页面。关于页提供项目来源及离线可读的开源许可。

## 准备与导入模型

只有对话模型能在推送目录后通过扫描注册。H2O 等决策模型、向量模型和重排模型只复制文件不会加入列表。已通过模型广场安装的模型可以离线加载。安装包本身不含模型权重。

| 分类 | 现有离线使用或导入方式 |
| --- | --- |
| 对话 | 将完整 MNN 模型目录推到 `model-imports/`，在模型页的「模型管理」里点「扫描已推送目录」。也可从此处选择文件夹或 ZIP 导入。 |
| 决策 | 可以离线加载已安装的模型。内置 Laya 另外支持固定目录识别，见下文。其他决策模型由模型广场在安装完成时注册。 |
| 向量 | 可以离线加载已安装的模型。模型广场安装完成时会注册。直接推送文件没有注册入口。 |
| 重排 | 可以离线加载已安装的模型。模型广场安装完成时会注册。直接推送文件没有注册入口。 |

### 推送对话模型目录

在电脑准备适配当前 App 的完整 MNN 包。检查 `config.json`、`llm_config.json`、分词器、模型及其配置引用的权重。可按模型发布页核对版本、文件大小或哈希。原始 safetensors、GGUF 或单独一个 `.mnn` 文件无法作为完整模型包导入。

推送目录位于 App 沙箱，HDC 用 `-b com.torry.turbochat` 选择调试应用。若还没有 `model-imports/`，打开模型页的「模型管理」，点一次「扫描已推送目录」先创建它。执行命令时从**模型目录的父目录**进入，源参数使用实际文件夹名：

```sh
hdc -t DEVICE_ID file send -b com.torry.turbochat Qwen3-4B-Instruct-2507-MNN /data/storage/el2/base/haps/entry/files/model-imports/
```

传输完成后再次扫描。模型出现在对话列表后，选中并加载。重复扫描同一个目录不会添加副本。 [HDC 命令参考](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/hdc/)

### 内置 Laya 的固定目录

有同版 Laya 预置包时，将原名的 `laya.mnn` 和 `laya.tokbin` 放在 `/data/storage/el2/base/haps/entry/files/laya-probe/`。重新打开 App 后，内置的 Laya 卡片会检查这两个文件和大小，再选择加载。这个目录只供内置 Laya 使用。H2O 等其他决策模型、向量及重排模型需先通过模型广场安装。

## 调用 API

从 App 的「API 服务」页启动服务。以该页端口为准，默认是 `8080`。开启鉴权时，将本机保存的 API Key 作为 `Authorization: Bearer ...` 传入。可以在服务启动后按需加载模型。先调用 `GET /v1/models` 并从返回值读取实际模型 ID，状态码 200 但列表为空表示当前没有已加载模型。

| 调用程序的位置 | Base URL |
| --- | --- |
| 与 Turbo 在同一台设备 | `http://127.0.0.1:8080` |
| 与 Turbo 在同一局域网的电脑 | 使用 App 服务页显示的设备地址和端口 |
| 通过 USB 连接断网设备的电脑 | 先做 HDC 正向转发，再访问电脑的 `http://127.0.0.1:18080` |

USB 转发示例。启用了鉴权时，使用由本机设置的 `TURBO_API_KEY`：

```sh
hdc -t DEVICE_ID fport tcp:18080 tcp:8080
curl -f -H "Authorization: Bearer ${TURBO_API_KEY}" http://127.0.0.1:18080/v1/models
hdc fport ls
```

以上是 Bash 写法。Windows PowerShell 使用 `curl.exe` 和 `$env:TURBO_API_KEY`。服务未启用鉴权时可去掉请求头。使用完毕可删除本次规则：

```sh
hdc -t DEVICE_ID fport rm tcp:18080 tcp:8080
```

| 任务 | 接口 |
| --- | --- |
| 对话与图片问答 | `POST /v1/chat/completions` 或 `POST /v1/responses`。示例见 [README 的 API 服务说明](../README.md#openai-兼容-api-服务)。断网设备使用 Base64 图片数据 URI。 |
| 候选选择、评分或是非判断 | `POST /v1/decisions`。准备决策模型，字段见 [决策 API](../README.md#决策-api)。 |
| 文本向量 | `POST /v1/embeddings`。准备向量模型，见 [向量 API](../README.md#向量-api)。 |
| 相关度重排 | `POST /v1/rerank`。准备重排模型，见 [重排 API](rerank-api.md)。 |
| 运行状态 | `GET /turbo/runtime`。字段见 [运行状态 API](runtime-api.md)。 |

## 验收和排查

- **安装**。HDC 回报成功后检查包名和版本。签名不匹配时核对设备已有的签名身份、目标设备是否在调试 Profile 内。未得到授权前保留现有安装和数据。
- **模型推送后未出现**。对话模型先核对父目录层级、配置引用的文件和传输结果，再到「模型管理」扫描。若是内置 Laya，核对固定目录、文件名和文件大小。其余模型须通过模型广场安装。
- **服务已开却连不上**。确认目标设备、服务端口和 `hdc fport ls`。若电脑端口被占用，另选一个空闲的本地端口。电脑设置了代理时，应让回环地址直连。服务页没有局域网地址时仍可走 USB。设备后台能力受设备和系统限制，检查时让 Turbo 保持前台。
- **请求已连通但推理失败**。401 时核对 API Key。模型列表为空或缺少目标 ID 时，先在正确分类加载模型。用该路由的正确请求格式做一次小型真实推理，记录模型 ID、接口、HTTP 状态和是否返回有效结果。

### 完整流程示例

电脑可联网、平板只有 USB、且用户需要首次安装时，可先下载和校验 HAP，再签名安装。准备一个合适的对话模型，推送、扫描并加载。启动服务并转发端口后，用 `/v1/models` 确认模型 ID，再发送一个简单的对话请求。验收成功以返回有效回答为准。
