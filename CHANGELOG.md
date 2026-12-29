# 更新日志

本项目遵循 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/) 规范记录版本变更。

## [1.0.1] - 2026-12-29

`versionCode`: `1000001`

### 新增
- **压缩 ROM 直读支持**：支持 `.zcci`、`.zcxi`、`.z3dsx` 格式直接读取，扩展 Azahar 子模块 `fd://` 白名单、元数据格式标签识别、`.z3dsx` 头部校验，并同步更新文件选择器与引导文案（`79aaa13`、`4d6c0b7`、`e4bd977`）
- **系统区域与语言设置**：设置页新增「系统」分组，支持 3DS 模拟区域、全区补丁（Region-Free Patch）、NAND 国家搜索与系统语言配置及 N-API 桥接（`def0783`、`f3360f3`）
- **物理手柄与 Switch Pro 兼容增强**（`56a86d7`、`3374848`）：
  - 接入 API 26.0.1 非标准手柄键监听、单键独占绑定与 Switch Pro 自动 Profile
  - 新增 Switch Pro 默认映射修正开关、双路按键捕获与自适应键名显示

### 修复与改进
- **3DSX/Z3DSX 校验加固**：抽取统一 3DSX/Z3DSX 头部校验逻辑，补充段对齐溢出检查与 128 MiB 体积上限保护（`311dcda`）
- **ROM 导入校验**：导入与重定位时前置校验文件扩展名，确保输出准确的格式错误提示（`6c4c217`）

### 构建
- 按 `assembleHap` / `assembleApp` 任务自动切换 `debug` 与 `default` 签名配置（`28d8b43`）

## [1.0.0] - 2026-12-28

`versionCode`: `1000000`

### 核心与渲染
- 基于 Azahar 2127.1.1（ARM64 / FastInterp / C++20）移植至 HarmonyOS NEXT
- 接入 `OHAudio` 低延迟音频与焦点中断恢复机制
- 支持 `OHNativeWindow` / OpenGL ES 呈现、`GL_EXT_buffer_storage` 持久环形缓冲映射，以及异步着色器编译、SPIR-V 与磁盘着色器缓存开关

### 游戏库与存储
- 支持 `.3ds`、`.cci`、`.cxi`、`.3dsx` 导入与 URI 持久化授权，以及 CIA 安装包批量解析、安装与卸载
- 应用用户数据目录迁移至公共存储 `Download/素荣`，并支持运行期目录切换与 `surong_log.txt` 日志输出
- 支持 2 槽位异步即时存档与存档打包导出

### 操控与界面
- 提供多点触控虚拟手柄（半透明深色玻璃风格、离线模拟吹气、双屏横竖屏布局）与物理手柄 Game Controller Kit 接入
- 完成素荣（`com.hachi.surong`）品牌迁移与五瓣花应用图标设计
- 采用 Material 3 纯平列表版式，支持多主题深浅色适配，并在关于页提供 GPLv3+ 声明与源码外链
