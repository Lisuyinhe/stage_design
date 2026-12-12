# 舞台走位导演助理

一个面向舞台编排、走位设计与分镜整理的本地桌面/手机工具。用自然语言描述调度，即可完成角色站位、机位取景、分镜记录与导出。

## 功能简介

- 自然语言编排角色走位、机位与舞台调度
- 顶视图 / 机位视图切换，支持触摸拖动、缩放与旋转
- 角色档案、身高体型、姿态与颜色管理
- 分镜新建、切换、排序、缩略图与复制
- 分镜表导出为 XLSX / ZIP
- 内置 AI 聊天助手，可接入任意 OpenAI 兼容服务
- 本地保存项目，Android 支持自动备份与从备份恢复

## 下载与安装

从 GitHub Releases 下载最新版本：

[前往 Releases](https://github.com/Lisuyinhe/stage_design/releases)

### Android

1. 下载 `arm64-v8a` APK。
2. 在手机上允许“安装未知来源应用”。
3. 打开 APK 完成安装。
4. 首次启动后可直接新建项目。

### Windows

当前不提供独立的 `stage_design.exe` 安装包，Windows 版通过源码运行：

1. 安装 Flutter 3.50.0，并将 `flutter\bin` 加入 PATH。
2. 在项目根目录双击 `run.bat` 启动应用。

也可以在终端运行：

```powershell
flutter pub get
flutter run -d windows
```

## 快速使用

1. 新建项目并填写项目名称。
2. 添加角色，设置初始位置、身高体型和姿态。
3. 在顶视图或机位视图中调整角色与镜头。
4. 使用聊天助手输入舞台指令，或手动编辑。
5. 保存当前分镜，继续编排下一个分镜。
6. 在分镜表页面预览并导出 XLSX / ZIP。

## AI 助手配置

应用**不内置任何 API Key**。首次使用 AI 前，请在：

**设置 → AI 服务（OpenAI 兼容）**

填写：

- Base URL
- 模型名
- API Key

Windows 还可选择使用系统环境变量保存 Key。

详细步骤、常见服务地址和错误处理见：

[AI 服务配置说明](docs/ai-configuration.md)

## 数据与隐私

- 项目数据保存在本机，不上传云端。
- AI 聊天内容只会发送给你配置的 AI 服务。
- API Key 只保存在本机配置中，不写入项目数据、导出文件或日志。
- Android 会自动把项目备份到 `下载/StageDesign/`；卸载重装后可从设置页或空项目页恢复。

## 反馈

遇到问题或有功能建议，欢迎在 GitHub Issues 中反馈。
