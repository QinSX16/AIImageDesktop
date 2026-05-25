DuckCU Image 2 图片生成工具

适合不会使用命令行的用户。双击启动，输入图片描述，即可生成图片。

第一次使用：
1. 双击“编辑配置.cmd”。
2. 在 duckcu-image.config.txt 里填写 API_KEY。
3. 确认 BASE_URL 是你的 DuckCU API 地址，通常是 https://43.160.227.47.sslip.io/v1。
4. 保存配置文件并关闭记事本。
5. 双击“双击生成图片.cmd”。
6. 输入想生成的图片内容，按 Enter 等待。

配置说明：
API_KEY          DuckCU API Key。请保密，不要公开分享。
BASE_URL         API 地址，例如 https://43.160.227.47.sslip.io/v1。
                 为了避免泄露密钥，必须使用 https:// 地址。
USER_AGENT      请求标识，默认 AIImageDesktop/1.0。一般不用修改。
MODEL            图片模型，默认 gpt-image-2。
SIZE             图片尺寸。可用：1024x1024、1536x1024、1024x1536、2048x2048、2048x1152、3840x2160、2160x3840。
QUALITY          质量。可用：low、medium、high、auto。
OUTPUT_FORMAT    输出格式。可用：png、jpeg、webp。
OUTPUT_DIR       图片保存目录，默认保存到桌面的 AI-Images 文件夹。
OUTPUT_PREFIX    输出文件名前缀。
OPEN_AFTER_SAVE  true 表示生成后自动打开图片，false 表示不自动打开。
SHOW_PROMPT      true 表示生成时显示完整描述，false 表示隐藏描述，适合截图求助时保护隐私。
MAX_DOWNLOAD_MB  当接口返回图片 URL 时，允许下载的最大文件大小，默认 100 MB。
PROMPT_PREFIX    自动加在用户描述前面的提示词，可留空。
PROMPT_SUFFIX    自动加在用户描述后面的提示词，可留空。

推荐描述示例：
一张现实级照片，女骑士骑着黑色战马穿过森林，电影感光影，真实盔甲，没有文字，没有水印

更稳定的英文示例：
A photorealistic female knight riding a black horse through a forest, cinematic lighting, realistic armor, no text, no watermark.

如果生成失败：
1. 检查 API_KEY 是否填写正确。
2. 检查 DuckCU 余额是否充足。
3. 检查 DuckCU 分组是否允许图片生成。
4. 如果提示 moderation_blocked，说明描述被安全审核拒绝，请改成非性感、非暴力、非违规的描述。

请勿把已经填写 API_KEY 的配置文件或整个文件夹发给别人。

Git 说明：
duckcu-image.config.txt 是本机私密配置，已经在 .gitignore 中排除，不应该提交。
需要公开配置示例时，请提交 duckcu-image.config.example.txt。
