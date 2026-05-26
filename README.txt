AIImageDesktop

一个适合普通用户双击使用的 AI 图片生成小工具。它调用 OpenAI 兼容的 Images API，例如 OpenAI 官方接口或支持 `/v1/images/generations` 的 API 中转服务。

## 适合解决什么问题

- 有 API Key，但不会写 curl、PowerShell 或代码。
- Codex / CLI / 第三方客户端里图片生成能力不可用。
- 中转服务支持图片模型，但手动保存 base64 图片太麻烦。
- Windows 用户希望双击启动、输入描述、自动保存图片。

## 第一次使用

1. 双击 `编辑配置.cmd`。
2. 在 `ai-image.config.txt` 里填写 `API_KEY`。
3. 根据你的服务商修改 `BASE_URL`。
   - OpenAI 官方接口通常是 `https://api.openai.com/v1`
   - API 中转服务请填写服务商提供的 `/v1` 地址
4. 保存配置文件并关闭记事本。
5. 双击 `双击生成图片.cmd`。
6. 输入想生成的图片内容，按 Enter 等待。

## 配置说明

`ai-image.config.txt` 是本机私密配置，不要提交到 Git，也不要发给别人。

`ai-image.config.example.txt` 是可公开提交的配置模板。

常用配置：

```text
API_KEY=你的 API Key
BASE_URL=https://api.openai.com/v1
USER_AGENT=AIImageDesktop/1.0
MODEL=gpt-image-2
SIZE=1024x1024
QUALITY=medium
OUTPUT_FORMAT=png
OUTPUT_DIR=%USERPROFILE%\Desktop\AI-Images
OUTPUT_PREFIX=image
OPEN_AFTER_SAVE=true
SHOW_PROMPT=true
MAX_DOWNLOAD_MB=100
DISABLE_KEEP_ALIVE=true
RETRY_COUNT=2
RETRY_DELAY_SECONDS=3
```

参数说明：

- `API_KEY`：你的 API Key，请保密。
- `BASE_URL`：OpenAI 兼容 API 地址，必须是 `https://`。
- `USER_AGENT`：请求标识，默认 `AIImageDesktop/1.0`。
- `MODEL`：图片模型，例如 `gpt-image-2`。
- `SIZE`：图片尺寸，可用 `1024x1024`、`1536x1024`、`1024x1536`、`2048x2048`、`2048x1152`、`3840x2160`、`2160x3840`。
- `QUALITY`：质量，可用 `low`、`medium`、`high`、`auto`。
- `OUTPUT_FORMAT`：输出格式，可用 `png`、`jpeg`、`webp`。
- `OUTPUT_DIR`：图片保存目录。
- `OPEN_AFTER_SAVE`：生成后是否自动打开图片。
- `SHOW_PROMPT`：生成时是否显示完整提示词。截图求助时可设为 `false`。
- `MAX_DOWNLOAD_MB`：当接口返回图片 URL 时，允许下载的最大文件大小。
- `DISABLE_KEEP_ALIVE`：是否禁用 HTTP Keep-Alive。默认 `true`，可减少旧连接复用导致的断开。
- `RETRY_COUNT`：临时网络错误或 5xx/429 错误时自动重试次数。
- `RETRY_DELAY_SECONDS`：每次重试前等待的秒数。
- `PROMPT_PREFIX` / `PROMPT_SUFFIX`：自动加在用户描述前后的提示词，可留空。

## 示例描述

中文：

```text
一张现实级照片，女骑士骑着黑色战马穿过森林，电影感光影，真实盔甲，没有文字，没有水印
```

英文：

```text
A photorealistic female knight riding a black horse through a forest, cinematic lighting, realistic armor, no text, no watermark.
```

## 失败排查

1. 检查 `API_KEY` 是否填写正确。
2. 检查服务商余额是否充足。
3. 检查服务商是否支持 `/v1/images/generations`。
4. 检查当前模型名是否正确，例如 `gpt-image-2`。
5. 如果提示 `moderation_blocked`，说明描述被安全审核拒绝，请改成非性感、非暴力、非违规的描述。

工具会尽量把常见错误翻译成更容易理解的提示：

- `401` / `invalid_api_key`：API Key 错误或过期。
- `403`：余额、权限、分组或图片生成权限不足。
- `404`：`BASE_URL` 或 `/v1/images/generations` 端点不支持。
- `model_not_found`：模型名不正确或没有模型权限。
- `400`：尺寸、质量、格式等请求参数不被支持。
- `408` / `timeout`：图片生成耗时太长，建议降低尺寸或质量。
- `429`：限流、余额不足或额度不足。
- `5xx`：服务商或上游 API 临时故障。
- `SSL/TLS` / connection closed：网络、代理、证书或长连接断开问题。

## Git 注意事项

- `ai-image.config.txt` 已在 `.gitignore` 中排除，不应该提交。
- 需要公开配置示例时，请提交 `ai-image.config.example.txt`。
- 不要把填写过 API Key 的配置文件、压缩包或整个文件夹发给别人。
