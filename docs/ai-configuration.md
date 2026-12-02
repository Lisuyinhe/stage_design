# AI 服务配置说明

本应用的 AI 聊天助手使用 **OpenAI 兼容接口**。你可以填写任意兼容服务的 Base URL、模型名和 API Key，不限于 DeepSeek。

> 应用不会内置任何 API Key。每个用户需要配置自己的 Key。

## 1. 需要准备什么

- 一个支持 OpenAI 兼容 `/chat/completions` 的服务地址；
- 该服务的模型名；
- 对应的 API Key；
- 模型最好支持工具调用（Tool Calls），否则舞台指令可能无法执行。

Base URL 不需要包含 `/chat/completions`，应用会自动追加。

示例：

| 服务 | Base URL | 模型名示例 |
| --- | --- | --- |
| OpenAI | `https://api.openai.com/v1` | `gpt-4o-mini` |
| DeepSeek | `https://api.deepseek.com` | `deepseek-chat` |
| OpenRouter | `https://openrouter.ai/api/v1` | 以服务商模型名为准 |
| 其他兼容服务 | 服务商提供的地址，通常以 `/v1` 结尾 | 服务商提供的模型 ID |

实际可用模型以服务商控制台为准。

## 2. Android 配置

1. 打开应用，进入 **设置**。
2. 找到 **AI 服务（OpenAI 兼容）**。
3. 填写：
   - **Base URL**
   - **模型名**
   - **API Key**
4. 点击 **保存配置**。
5. 点击 **测试连接**，确认提示“连接成功，模型可用”。
6. 返回项目列表，进入项目后切换到 **聊天** Tab 使用。

说明：

- Android 端不提供系统环境变量模式，直接填写 API Key。
- API Key 只保存在本机应用私有目录，不进入 APK，也不会随项目备份导出。
- 重新安装应用后，AI 配置不会自动恢复；重新填写即可。项目数据可通过“从备份恢复”恢复。

## 3. Windows 配置

Windows 支持两种方式。

### 方式 A：直接填写 API Key

与 Android 相同：

1. 设置 → AI 服务（OpenAI 兼容）；
2. 填写 Base URL、模型名、API Key；
3. 保存配置并测试连接。

API Key 保存在本机：

```text
%LOCALAPPDATA%\StageDesign\ai_config.json
```

### 方式 B：使用系统环境变量

1. 在设置页选择 **系统环境变量**。
2. 填写：
   - Base URL
   - 模型名
   - **API Key 环境变量名**，例如 `OPENAI_API_KEY`
3. 保存配置。
4. 在系统中设置该环境变量，然后重新启动应用或重新进入项目。

PowerShell 临时设置（仅当前终端）：

```powershell
$env:OPENAI_API_KEY = "你的 API Key"
```

PowerShell 持久设置：

```powershell
setx OPENAI_API_KEY "你的 API Key"
```

设置后需要重新打开终端和应用。此模式不会把 Key 写入应用配置文件。

## 4. 测试连接会做什么

点击 **测试连接** 后，应用会向：

```text
{Base URL}/chat/completions
```

发送一次最小的非流式聊天请求，用于验证：

- 地址是否可访问；
- API Key 是否有效；
- 模型名是否存在；
- 服务是否限流。

常见提示：

| 提示 | 处理 |
| --- | --- |
| API Key 无效或无权访问该模型 | 检查 Key、权限和模型名 |
| Base URL 或模型名不正确 | 检查地址是否包含正确的 `/v1` 等路径前缀 |
| 请求被限流 | 稍后再试或检查服务商额度 |
| 连接超时 / 无法连接 | 检查网络、代理、Base URL 是否可从本机访问 |
| 服务返回 HTTP 4xx/5xx | 查看服务商文档和账户状态 |

## 5. 注意事项

- 不要把 API Key 发到公开仓库、截图或聊天记录中。
- 建议使用单独的个人 Key，并在服务商后台设置消费上限。
- 应用不会在日志中输出 Key；但本机配置文件本身包含 Key，请不要把该文件发给别人。
- 公开分发应用时，不建议让所有用户共用一个 Key；应改为服务端代理，由服务端保存 Key 并做额度控制。
- 自建 HTTP 服务在 Android 上可能被系统明文流量策略拦截，优先使用 HTTPS。

## 6. 配置保存位置

| 平台 | 文件 |
| --- | --- |
| Android | 应用私有目录 `StageDesign/ai_config.json` |
| Windows | `%LOCALAPPDATA%\StageDesign\ai_config.json` |

环境变量模式下，该文件只保存 Base URL、模型名和环境变量名，不保存 Key。

## 7. 隐私说明

聊天内容会发送到你配置的 AI 服务。使用前请阅读对应服务商的隐私政策和数据处理条款。
