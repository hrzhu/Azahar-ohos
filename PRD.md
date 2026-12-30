# 素荣（Surong）产品需求文档（PRD）

## 1. 文档元信息与变更记录

| 字段 | 内容 |
| :--- | :--- |
| **产品名称（桌面显示名）** | `素荣`（非官方社区移植独立品牌，应用名与包名均避免包含 `Azahar`） |
| **包名（`bundleName`）** | `com.hachi.surong` |
| **当前版本目标** | `v1.0.0`（MVP 单机手机版） |
| **上游核心基准** | [azahar-emu/azahar](https://github.com/azahar-emu/azahar/tree/2127.1.1) Tag `2127.1.1` |
| **开源协议** | GPLv3+（衍生代码公开发布时需履行对应源码开源义务） |
| **开发工具链（强制）** | **DevEco Studio `26.0.1`**（工程由该版本手动创建，`hvigor`/OHPM/NDK 均以该版本为准） |
| **最低兼容版本** | HarmonyOS NEXT **API 20**（Compatible SDK `6.0.0`） |
| **目标 SDK 与架构** | `targetSdkVersion` 对齐 `26.0.1`，`arm64-v8a`，模块名 `entry`，向导选 `Toolchain Default`（由 CMake 统一强制 `C++20`） |
| **真机验证基线** | HarmonyOS 7.0.0（API 26）手机真机 + `hdc` 调试（兼顾 API 20 向后兼容审查） |
| **目标设备形态** | v1.0 仅适配 **手机（`phone`）**，支持竖屏与横屏 |
| **AI 协作模型体系** | **纯 Gemini 体系**（高推理主力档 + 高性价比快跑档按模块分工） |
| **文档维护规则** | 任何需求新增、删减或架构变更，**必须先更新本文档并单独提交**，再修改代码 |

### 变更记录

| 日期 | 版本 | 变更内容 | 提交说明 |
| :--- | :--- | :--- | :--- |
| 2026-12-24 | v1.0.0 | 初始化 PRD：锁定 Azahar `2127.1.1`、API 20、FastInterp 无 JIT、纯离线单机、双 Skill 约束与 Git 提交规范 | `docs(prd): 初始化 Azahar 鸿蒙版 v1.0 PRD` |
| 2026-12-24 | v1.0.1 | 明确写入 **DevEco Studio `26.0.1`** 开发环境约束，并补充手动 `Native C++` 工程基线（`entry` 模块） | `docs(prd): 明确 DevEco Studio 26.0.1 开发环境与工程基线` |
| 2026-12-24 | v1.0.2 | 确认向导 C++ 标准选 `Toolchain Default`（由 CMake 统一强制 `C++20`）；锁定纯 Gemini 分档模型策略并更新 Commit 示例 | `docs(prd): 锁定 Toolchain Default 基线与纯 Gemini 模型分工策略` |
| 2026-12-24 | v1.0.3 | 实查 Azahar `2127.1.1` CMake 与鸿蒙 NDK 头文件：校准实际裁剪开关名（`ENABLE_ROOM`/`ENABLE_GENERIC` 等）、平台宏（`VK_USE_PLATFORM_OHOS`/`OHOS_PLATFORM`）并锁定沿用 `libentry.so` | `docs(prd): 校准 Azahar 2127.1.1 实际 CMake 裁剪开关与鸿蒙 NDK 平台宏` |
| 2026-12-25 | v1.0.4 | 统一全篇共享库命名为 `libentry.so`（含 `types/libentry/`）；回填 Phase 1 真机双后端与 ThinLTO 实测结论；补充 `ENABLE_FFMPEG=OFF` 风险排查备忘；确认保留 `.3ds`/`.cci`/`.cxi`/`.3dsx` 四格式支持 | `docs(prd): 同步 Phase 1 实测结果、libentry 命名与 FFmpeg 风险备忘` |
| 2026-12-25 | v1.0.5 | 实查 API 20/26 SDK 确认 `fileShare.persistPermission`/`activatePermission` 依赖受限 ACL 权限 `ohos.permission.FILE_ACCESS_PERSIST`，补充零权限单机应用下的 URI 临时授权与降级恢复策略 | `docs(prd): 补充 API 20 URI 权限持久化实测与降级策略` |
| 2026-12-25 | v1.0.6 | 真机实测验证 `ohos.permission.FILE_ACCESS_PERSIST` 为静默普通权限且杀进程冷启动可直接免重定位启动外置 ROM；将权限基线更新为仅声明 `FILE_ACCESS_PERSIST`，保留 `canIUse` 能力检测与重新定位降级分支 | `docs(prd): 更新权限基线为仅声明静默 FILE_ACCESS_PERSIST 并记录真机持久化结论` |
| 2026-12-25 | v1.0.7 | 补充 Game Controller Kit C API（`libohgame_controller.z.so`）`@since 21` 实查结论与运行时 `dlopen`/`dlsym` API 20 优雅降级策略；新增 `ohos.permission.VIBRATE` 静默普通权限支持 `FR-04` 虚拟手柄触感反馈，权限基线更新为仅声明 2 项静默权限 | `docs(prd): 同步 Game Controller Kit API 21 动态加载兼容策略与 VIBRATE 静默权限基线` |
| 2026-12-25 | v1.0.8 | 新增「异步着色器编译（Async Shaders）」开关：缓解 Vulkan 后端首次触发新场景/特效时同步管线编译导致的瞬时掉帧（真机《ALBW》实测单秒跌至 ~14 FPS）；实查上游 `RasterizerVulkan` 仅在构造时读取 `async_shader_compilation`，确定为重启游戏后生效；GLES 后端强制保持关闭作为安全回退；默认关闭以便真机前后对比 | `docs(prd): 新增异步着色器编译开关需求与 GLES 安全回退策略` |
| 2026-12-25 | v1.0.9 | 删除 `FR-07`（应用内首次启动隐私弹窗）及 `rawfile/privacy.html`/`PrivacyDialog` 规划（隐私声明统一由华为 AGC 商店标准托管服务提供，仅在「关于」页保留离线单机合规说明）；回填 Phase 2 与 Phase 3（含异步着色器编译）真机验收结论；更新第 10 节断网回归清单与双静默权限审计口径 | `docs(prd): 移除应用内隐私弹窗需求并同步 Phase 2/3 实测结论至 v1.0.9` |
| 2026-12-27 | v1.0.10 | 去品牌化与商标合规调整：因本项目为非官方 HarmonyOS NEXT 移植，将应用显示名更名为「素荣」、包名迁移为 `com.hachi.surong`；同步更新全部面向用户的 UI 文案、存档导出文件名（`surong_saves_*.zip`）、沙箱数据目录（`/files/surong/`）及 Preferences 名称（`surong_*`）；在「关于」页明确标注非官方移植与无隶属关系声明并保留 GPLv3+ 上游致谢；内部代码标识符与 `third_party/azahar` 子模块路径保持不变 | `docs(prd): 去品牌化迁移至素荣（com.hachi.surong）并补充非官方移植合规规范` |
| 2026-12-27 | v1.0.11 | 全应用 UI 对齐上游 Android 版（Material 3 视觉体系与非品牌素材复用）：在严格保留「素荣」独立名称、应用图标与纯离线合规前提下，合法复用 `third_party/azahar/src/android`（同属 GPLv3+）中的虚拟手柄 PNG 贴图、`no_icon.png`、功能性矢量图标（转 SVG）及 `citra_colors.xml` 浅/深色主题色板；主界面升级为三栏底部导航（应用 / 搜索 / 选项）+ 无顶栏描边游戏卡片（含区域元数据与跑马灯标题）+ 长按游戏详情底栏；设置页与关于页升级为 Material 3 纯平列表与分割线排版；模拟页升级为原版贴图虚拟手柄（含十字键八向旋转）、加载进度卡片、阴影性能浮层及左侧滑出式游戏内抽屉菜单 | `docs(prd): 更新 UI 与素材设计基线至对齐 Android 版 Material 3（v1.0.11）` |
| 2026-12-27 | v1.0.12 | 主界面与关于页体验精简：主界面「应用」Tab 右下角默认开启 `+` 悬浮按钮（FAB）快捷导入 ROM；底部「选项」Tab 移除与设置页重复的「主题」与「存档与用户数据」两项；去除面向用户文案中的“复刻 Android”表述；「关于」页仓库指向衍生工程 `https://github.com/hrzhu/Azahar-ohos`，隐藏明文网址并改为「查看代码」按钮通过系统 `openLink` 交由系统浏览器打开（应用自身仍零 `INTERNET` 权限） | `docs(prd): 更新主界面 FAB、选项页精简与关于页查看代码外链交互（v1.0.12）` |
| 2026-12-27 | v1.0.13 | 图形高级开关透出与模拟页 HUD 精简：通过 N-API 与设置页向用户暴露「启用 SPIR-V 着色器」「禁用 SPIR-V 优化器」「磁盘着色器缓存」三项开关（默认均开启，下次启动/重启生效）；移除游戏运行界面的右上角设置按钮（统一通过系统侧滑返回呼出左侧抽屉菜单）；将性能浮窗移至右上角并精简为仅显示 `VK`/`GL` 与实时 FPS（去除百分比） | `docs(prd): 暴露 SPIR-V 与磁盘着色器缓存设置并精简模拟页右上角 HUD（v1.0.13）` |
| 2026-12-27 | v1.0.14 | 虚拟手柄视觉回退：按真机手感偏好，将虚拟手柄浮层恢复为原有的半透明深色玻璃圆键/十字键与彩色 ABXY 描边风格，保留其余 Material 3 页面与左侧抽屉菜单 | `docs(prd): 虚拟手柄恢复半透明深色玻璃风格（v1.0.14）` |
| 2026-12-27 | v1.0.15 | 新增 `.cia` / `.zcia` / `.bcia` 安装包导入、安装与卸载功能：复用现有「+」入口与「选项 → 添加应用」（同步补充 `.cia` 文案），多选按后缀自动分流；扩展 `third_party/azahar` 的 `fd://` 白名单并接入 `Service::AM::InstallCIA` / `CheckCIAToInstall` / `UninstallProgram` 及异步 N-API 进度回调；新增 `CiaInstallSheet` 四阶段弹窗（加密与格式校验、1.1× 空间预检、亮屏真实进度、结果明细），支持游戏本体/试玩入库及更新补丁/DLC 安装生效；启动已安装 CIA 时按需校验沙箱内容（不做启动期扫描）；移除已安装 CIA 时询问「卸载并释放空间（保留存档）」或「仅移除记录」 | `docs(prd): 新增 CIA 安装包导入、安装与卸载功能规范（v1.0.15）` |
| 2026-12-27 | v1.0.16 | 对齐 PRD 内部措辞与实装状态：修正 §8/§10 中与 `v1.0.12` / FR-06 冲突的「禁止拉起浏览器」旧表述（改为用户主动点击「查看代码」时通过系统 `openLink` 交由系统浏览器打开，断网/失败自动降级复制链接，应用自身零 `INTERNET` 权限）；修正 §9 Phase 3 过时的 3~5 槽位表述以对齐 FR-05 的 2 槽位即时存档；同步记录启动/重启 N-API 接口异步化（`Promise<LaunchResult>`） | `docs(prd): 对齐 PRD 关于页外链与 2 槽位即时存档表述（v1.0.16）` |
| 2026-12-27 | v1.0.17 | 用户数据目录迁移至公共存储：在严格保持零新增权限（仍仅声明 `FILE_ACCESS_PERSIST` 与 `VIBRATE` 两项静默普通权限）的前提下，通过 `DocumentViewPicker` 的 `DocumentPickerMode.DOWNLOAD` 一键免选路径挂载公共目录（系统「文件管理」显示为 `我的手机/Download/素荣`，底层映射 `/storage/Users/currentUser/Download/com.hachi.surong/`），统一存放 `sdmc/`、`nand/`、`states/`、`log/`（日志文件去品牌化为 `surong_log.txt`）、`shaders/`、`config/`、`sysdata/`、`cheats/`、`load/`、`dump/`；内置 C++ POSIX 探针（`probeDirectoryWritable`）与沙箱降级兜底、运行期安全目录切换（`switchUserDirectory`）与日志后端重开能力；设置页数据管理同步展示当前存储目录与 `log/` 概览 | `docs(prd): 将应用用户数据目录迁移至公共存储 Download/素荣（v1.0.17）` |
| 2026-12-27 | v1.0.18 | 主界面空状态与底栏精简：移除应用列表为空时与右下角 `+` FAB 冗余的居中「添加应用」按钮并精简提示文案；修复非全屏窗口下底栏叠加 `TYPE_NAVIGATION_INDICATOR` 导致的底部留白偏大问题，恢复 Material 3 80vp 对称留白 | `docs(prd): 移除空列表冗余按钮并修正底栏对称留白（v1.0.18）` |
| 2026-12-28 | v1.0.19 | 物理手柄兼容性增强与自动签名切换：运行时动态接入 Game Controller Kit `@since 26.0.1` 非标准按键监听（`OH_GamePad_ButtonNonstandard_*`）及 ArkUI `KeyEvent` 兜底转发（API 20~25 无害降级），修复部分手柄键值（如 `2313`）丢键与映射无效问题；手柄自定义映射改为 1 对 1 独占绑定（重绑新实体键自动释放该 3DS 键原有绑定）并支持原生轮询捕获模拟扳机与非标准键；针对当前鸿蒙系统下 Switch Pro（`0x057E:0x2009`）默认键位错位及右肩键 `R` 与 `Home` 撞码问题，新增内置 Switch Pro 自动识别 Profile（截图键映为 3DS `Home`）与自适应键名显示，并在设置页提供可关闭开关「修复华为 Switch Pro 手柄默认映射」（默认开启）；根 `hvigorfile.ts` 按 `assembleHap` / `assembleApp` 自动切换 `debug` 与 `default` 签名 | `docs(prd): 完善物理手柄非标准键兼容、单键独占绑定与 Switch Pro 修正开关（v1.0.19）` |
| 2026-12-29 | v1.0.20 | 新增 Z3DS 压缩 ROM 格式直读支持（`.zcci` / `.zcxi` / `.z3dsx`）：扩展 `third_party/azahar` 的 OHOS `fd://` 只读白名单与文件选择器过滤规则，复用上游 `Z3DSReadIOFile`（`zstd_seekable`）与独立逻辑偏移 `pread` 实现外置压缩 ROM 零整包拷贝导入、SMDH 元数据与图标解析、直读游玩、重定位及即时存档；在原生元数据层识别并区分显示 `ZCCI` / `ZCXI` / `Z3DSX` 格式标签，并补充 `.z3dsx` 解压头部边界校验；不引入应用内压缩/解压转码工具 | `docs(prd): 新增 .zcci/.zcxi/.z3dsx 压缩 ROM 直读支持规范（v1.0.20）` |
| 2026-12-29 | v1.0.21 | 对齐 Android 端新增「系统」设置分组：新增**模拟区域（Region）**（默认「自动选择」，可选日/美/欧/澳/中/韩/台，透传至 `Settings::values.region_value`）、**解除区域锁（应用全区补丁）**开关（默认开启，透传至 `Settings::values.apply_region_free_patch`）、**国家/地区**（133 项，支持搜索与常用置顶）及**系统语言**（12 项）四项设置；其中国家/地区与系统语言直接读写 3DS NAND 配置存档（`Service::CFG::Module` -> `nand/.../sysdata/00010017/00000000/config`）以作为单一数据源并天然跟随公共/沙箱目录切换，区域与国家不匹配时弹出兼容提示 | `docs(prd): 新增系统区域、全区补丁、国家与语言设置规范（v1.0.21）` |
| 2026-12-31 | v1.0.22 | 新增离线「作弊码（Cheats）」功能：内置 `FlagBrew/Sharkive` 离线 3DS 作弊码数据库（`rawfile/cheats/3ds.json`，GPLv3）与独立中文译名映射表（`rawfile/cheats/3ds_zh.json`）；桥接 Azahar 核心 `Cheats::CheatEngine` 实现运行期实时启用/停用、新增、编辑、删除与一键关闭，并持久化至用户数据目录 `cheats/<TitleID>.txt`；游戏内左侧抽屉菜单在「即时存档」下方新增「作弊码」二级视图，自动按当前运行游戏的 16 位 Title ID 匹配内置库并与本地自定义作弊码合并展示，系统语言为中文时主标题显示中文译名并保留英文原名作为次级副标题，非中文环境直接显示原版英文名；「关于」页同步补充 `FlagBrew/Sharkive` 开源致谢 | `docs(prd): 新增离线作弊码引擎、内置双语数据库与游戏内抽屉 UI 规范（v1.0.22）` |

---

## 2. 项目背景、目标与核心技术决策

### 2.1 项目背景
将开源 Nintendo 3DS 模拟器 **Azahar `2127.1.1`** 移植至 HarmonyOS NEXT 手机端，提供原生 ArkUI 交互体验与可用的本地离线游玩能力。

### 2.2 核心决策与取舍理由
1. **首版禁用 JIT，采用 FastInterp 软件解释器**
   - HarmonyOS NEXT 默认限制应用申请可写可执行匿名内存（`ALLOW_WRITABLE_CODE_MEMORY` 属受限 ACL 权限，审批存在不确定性）。
   - Azahar `2127` 系列针对 iOS 无 JIT 环境引入了高性能解释器 **FastInterp**，底层为纯软件实现，不依赖平台私有 API，且与鸿蒙 NDK（Clang/LLVM + ARM64）同源。
   - **决策**：v1.0 关闭 Dynarmic JIT，默认启用 FastInterp 并开启 `-O3` 与 ThinLTO，彻底绕开受限内存 ACL 权限审批。
2. **完全离线单机化（合规与上架优先）**
   - 移除全部联网、联机房间、遥测、在线更新与 Discord RPC 功能，`module.json5` 不声明 `ohos.permission.INTERNET`。
   - **目的**：满足华为应用市场（AppGallery Connect）「单机 APP」申报条件，通常可豁免耗时的工信部 APP 备案流程，同时大幅降低审核阻力。
3. **双图形后端保底（Vulkan + OpenGL ES 3.2）**
   - 麒麟 Maleoon GPU 架构较新，复杂模拟器渲染在部分驱动版本下可能出现着色器或扩展兼容异常。
   - **决策**：同时编译并接入 Vulkan 与 OpenGL ES 3.2，默认 Vulkan，允许用户在设置内一键切回 OpenGL ES 3.2。
4. **原生音频与外设接口**
   - 音频放弃 Cubeb/OpenAL/Oboe，直接使用鸿蒙 NDK **OHAudio** 实现轻量级低延迟 PCM 输出。
   - 物理手柄通过运行时 `dlopen`/`dlsym` 动态加载 **Game Controller Kit C API**（`libohgame_controller.z.so`，实查符号为 `@since 21`），仅解析 `@since 21` 接口；API 20 机型优雅降级不崩溃，`libentry.so` 保持 100% API 20 动态依赖兼容。
5. **独立品牌与非官方移植标识边界（`v1.0.10` 新增）**
   - 本项目属于基于上游 Azahar 开源代码的**非官方 HarmonyOS NEXT 移植版本**，为避免商标与品牌混淆，应用展示名（`素荣`）、包名（`com.hachi.surong`）、面向用户的 UI 文案、存档导出文件名（`surong_saves_*.zip`）、日志文件名（`surong_log.txt`）、公共数据目录（`我的手机/Download/素荣`，底层 `Download/com.hachi.surong/`，沙箱降级目录 `/files/surong/`）及 Preferences 名称（`surong_*`）均不包含 `Azahar` 名称。
   - 同时严格履行 GPLv3+ 协议义务：在「关于」页清晰说明本项目为非官方衍生移植、与上游 Azahar 官方团队无隶属关系，并完整保留上游版本基准（Tag `2127.1.1`）、开源许可声明与仓库致谢；内部代码标识符（如 C++ `namespace AzaharOhos`、颜色 token `azahar_*`）及 `third_party/azahar` 子模块路径保持稳定，降低不必要的代码改动与回归风险。

---

## 3. 前置工程约束与 AI 协作规范（Antigravity 必读）

> **强制要求**：在每个 Phase 动手编写代码或修改构建脚本之前，必须先核查并遵守以下所有规范。

### 3.1 开发环境与工程基线（DevEco Studio `26.0.1`）
1. **IDE 与工具链版本锁定**：本项目使用 **DevEco Studio `26.0.1`** 进行开发、Sync、构建与真机调试。
   - 所有工程配置文件（`hvigor/hvigor-config.json5`、`build-profile.json5`、`modelVersion`、`externalNativeOptions`、`oh-package.json5` 等）**必须严格兼容 DevEco Studio `26.0.1`**。
   - 禁止擅自修改、降级或套用早期 DevEco Studio（如 4.x / 5.x）的旧字段与已废弃构建语法。
   - 命令行验证（如 `hvigorw`、`ohpm`、CMake/NDK、`hdc`）需与 DevEco Studio `26.0.1` 配套工具链保持一致；若当前代理环境中无法直接调用 GUI Sync，修改配置后必须明确列出需要开发者在 DevEco Studio `26.0.1` 中执行的验证步骤。
2. **基于现有手动工程增量开发**：
   - 工程由开发者在 DevEco Studio `26.0.1` 中通过 **`Native C++`** 模板手动创建：`bundleName` 已于 `v1.0.10` 统一迁移为 `com.hachi.surong`（变更 `bundleName` 后须在 DevEco Studio 的 **Signing Configs** 重新签发对应 `.p7b` Profile），`moduleName` 为 `entry`，Compatible SDK 为 `6.0.0（API 20）`，设备类型仅 `Phone`，C++ 标准在向导中选择 **`Toolchain Default`**（因向导未提供 `C++20` 选项）。
   - Phase 1 须核查 `entry/build-profile.json5` 的 `cppFlags` 不含冲突的旧 `-std=` 参数，并在顶层 `CMakeLists.txt` 中统一强制开启 `C++20`（`set(CMAKE_CXX_STANDARD 20)`）。
   - **禁止推倒重建或覆盖 IDE 生成的基础工程脚手架**，必须在现有模板上做增量修改；原生共享库统一沿用默认模板生成的 `libentry.so`（对应 `CMakeLists.txt`、`entry/oh-package.json5`、`entry/src/main/cpp/types/libentry/Index.d.ts` 与全部 ArkTS 引用）。
3. **双版本边界意识**：
   - 虽然开发 IDE 与真机为 `26.0.1` / HarmonyOS 7.0.0（API 26），但最低兼容版本锁定为 **API 20（`6.0.0`）**。接入任何系统 API 或 NDK C API 时必须核查 `@since 20` 标记，避免误用高于 API 20 且未做版本判定的接口。

### 3.2 本地 Skill 规范约束
1. **鸿蒙开发规范**：参考本地工程目录中已安装的 [`harmony-next.skills`](https://github.com/linhay/harmony-next.skills)
   - 严格遵守 ArkTS / ArkUI 语法约束、Stage 模型生命周期、API 20 可用接口边界与 N-API / NDK 安全实践。
2. **UI 视觉、布局与素材对齐规范（`v1.0.11` 修订）**：
   - **视觉与交互对齐上游 Android 版**：全应用界面（主界面三栏底部导航、描边游戏卡片与跑马灯标题、长按游戏详情底栏、独立搜索与选项页、Material 3 纯平设置与关于页、原版贴图虚拟手柄、左侧滑出式游戏内抽屉菜单与加载卡片）尽可能与上游 `third_party/azahar/src/android`（Material 3 浅/深色及多主题色体系）保持一致。
   - **合法素材复用边界**：`third_party/azahar/src/android` 与本项目同为 GPLv3+ 开源工程，可自由复用其中的非品牌 UI 素材（虚拟按键 PNG 贴图、`no_icon.png`、功能性矢量图标与色板定义）；但**严禁引入上游应用名称（`Azahar` / `Citra`）与官方 Logo（`ic_citra*` / `ic_launcher*`）**，应用名、桌面图标、「选项」页与「关于」页头部图标始终使用「素荣」独立品牌素材。
   - **鸿蒙平台体验底线**：结合本地 [`HarmonyOS-Design`](https://github.com/dososo/HarmonyOS-Design) 与 [`harmony-next.skills`](https://github.com/linhay/harmony-next.skills)，确保深浅色模式自适应、系统避让区（状态栏/挖孔屏/底部手势导航条）、无障碍语义、API 20 兼容性与顺滑交互性能。

### 3.3 Git 仓库与提交流程规范
1. **仓库与子模块**
   - 工程根目录由 Git 管理，配齐 `.gitignore`（排除 `build/`、`.cxx/`、`oh_modules/`、`local.properties`、签名密钥与临时 `.p7b/.cer` 文件、测试 ROM 等大文件）。
   - Azahar `2127.1.1` 作为 Git Submodule 挂载于 `third_party/azahar`，锁定具体 tag/commit；尽量通过顶层 CMake 与胶水层隔离改动，若确需修改上游源码（如 `#ifdef __OHOS__` 最小补丁），必须清晰记录补丁范围，禁止混入无关格式化改动。
2. **PRD 先行（变更留痕）**
   - 开发过程中如遇需求增删、范围调整、架构变更或兼容性妥协，**必须先更新本 `PRD.md`（含变更记录表）并独立提交**，再实施对应代码改动。
3. **按功能分步原子提交**
   - 禁止将整个 Phase 的所有变更打包成一个巨大的 Commit。
   - 必须按独立功能点或模块分步验证、分步提交（例如：CMake 裁剪、musl 编译适配、XComponent 窗口桥接、OHAudio Sink、文件导入、虚拟手柄等各自独立提交）。
4. **Commit Message 格式（必须标注模型）**
   - 统一使用 Conventional Commits 格式，并在**结尾明确标注当前执行该次提交的 Gemini 模型名称**：
     ```text
     <type>(<scope>): <简洁中文描述> [model: <实际执行模型名>]
     ```
   - 合法 `<type>`：`docs` / `build` / `feat` / `fix` / `refactor` / `perf` / `test` / `chore`。
   - 示例：
     ```text
     docs(prd): 更新渲染后端默认策略与回退逻辑 [model: Gemini 3.5 Flash]
     build(ndk): 配置 API 20 arm64-v8a 与 FastInterp ThinLTO 裁剪 [model: Gemini 4 Neon]
     feat(audio): 接入 OHAudio 低延迟音频输出 Sink [model: Gemini 4 Neon]
     feat(ui): 实现横竖屏双屏布局与安全区避让 [model: Gemini Helium]
     ```

### 3.4 AI 模型分工策略（纯 Gemini 体系）
为平衡底层排错稳定性与额度消耗，各阶段按如下分档切换模型（每完成一个原子 Commit 后建议新开上下文，避免冗长编译日志拖累额度）：

| 阶段 | 主力推荐档位 | 省额度切换场景 |
| :--- | :--- | :--- |
| **Phase 1：NDK 构建与最小画面跑通** | **高推理主力档**（`Gemini 4 Neon` / `Pro (High)`） | 仅文档与 `.gitignore` 可用 `Flash` / `Helium` |
| **Phase 2：音画与本地文件闭环** | **高推理主力档**（负责 OHAudio、线程状态机、`fd` 透传） | 基础游戏库列表 UI 与 picker 封装切 `Pro (Low)` / `Flash` |
| **Phase 3：双屏布局、操控与即时存档** | **前后端拆档**：C++/手柄/存档用 **Neon / Pro (High)**；ArkUI 布局与浮层用 **Pro (Low) / Flash** | 虚拟按键微调、避让区和悬浮菜单交互全用 `Flash` / `Helium` |
| **Phase 4：设置页、离线合规与回归** | **高性价比快跑档**（`Flash` / `Helium` / `Pro (Low)`） | 仅真机回归遇原生层闪退/内存泄漏时切回 `Neon` / `Pro (High)` |

### 3.5 签名与多端同步说明
- 发布签名可沿用开发者现有鸿蒙 Release 证书配置（如 `hachi_signing_key`，密钥文件严禁提交至 Git 仓库）。
- 若在 Linux 宿主与 Windows VM（运行 DevEco Studio `26.0.1`）间通过 Syncthing 同步目录，需留意 `third_party/azahar` 子模块内的符号链接与 `.git` 状态一致性，避免同步冲突覆盖构建缓存或破坏子模块索引。

---

## 4. 产品范围定义（v1.0）

| 维度 | v1.0 必须实现（In-Scope） | v1.0 明确不做（Out-of-Scope） |
| :--- | :--- | :--- |
| **设备形态** | 手机（竖屏 + 横屏，含挖孔屏/安全区适配） | 平板、折叠屏展开态专属布局、PC/2in1、手表 |
| **CPU 核心** | Azahar `2127.1.1` + **FastInterp**（无 JIT） | Dynarmic JIT、`ALLOW_WRITABLE_CODE_MEMORY` ACL |
| **网络能力** | **纯离线单机**，零网络权限、零账号体系 | 联机大厅、局域网/在线房间、自动更新、遥测、Discord RPC、云存档 |
| **ROM 格式** | 用户本地导入的未加密 `.3ds` / `.cci` / `.zcci` / `.cxi` / `.zcxi` / `.3dsx` / `.z3dsx`（原位置直读，其中 `.zcci`/`.zcxi`/`.z3dsx` 复用 Azahar `2127.1.1` 上游 `Z3DSReadIOFile` 可寻址 Zstandard 流式随机解压，不拷贝进沙箱；Azahar `2127.1.1` 上游已原生恢复 `.3ds` 识别），以及未加密 `.cia` / `.zcia` / `.bcia` 安装包（支持游戏本体/试玩、更新补丁与 DLC 安装至内置虚拟 SD 卡 / NAND） | 加密 ROM/CIA、应用内压缩/解压转码工具、内置游戏/BIOS/密钥、联网刮削封面、通用压缩包（`.zip`/`.7z`）内直接流式读取 |
| **图形渲染** | Vulkan（默认）与 OpenGL ES 3.2 双后端切换、1x / 2x 内部分辨率 | 自定义后处理着色器包管理、高倍率超分（3x+ 暂不作为宣传保证项）、纹理包替换 |
| **音频** | OHAudio 低延迟输出、静音/音量开关 | 空间音频、音频设备热插拔高级路由 |
| **输入外设** | 虚拟触控手柄、下屏直接触摸、Game Controller Kit 蓝牙/USB 手柄 | 相机（返回黑/空帧）、麦克风（以虚拟“模拟吹气”键替代）、Amiibo/NFC、自定义宏 |
| **存档能力** | 游戏内原生存档（`sdmc`/`nand`）+ 2 个快捷即时存档槽位（1.0 版开放，更多槽位规划在后续 Pro 版实现）+ 存档目录查看/导出 | 云同步、自动定时快照 |
| **作弊码（Cheats）** | 离线内置 `FlagBrew/Sharkive` 3DS 作弊码库（`3ds.json` + 独立中文译名表 `3ds_zh.json`）、按游戏 Title ID 自动匹配、游戏内实时开关与手动新增/编辑/删除（持久化至 `cheats/<TitleID>.txt`） | 联网在线下载/同步作弊码数据库、CTRPluginFramework `.plg` 插件运行、内存搜索器 |
| **权限策略** | **仅声明 2 项系统静默普通权限（`system_grant`，无运行时弹窗）**：`ohos.permission.FILE_ACCESS_PERSIST`（持久化用户通过 `DocumentViewPicker` 主动选取的 ROM URI）与 `ohos.permission.VIBRATE`（`FR-04` 虚拟手柄轻震动触感反馈）；严禁声明 `INTERNET`、`CAMERA`、`MICROPHONE`、`LOCATION`、`BLUETOOTH` 或任何危险权限 | 任何需弹窗向用户申请的运行时危险权限及 `INTERNET`、`BLUETOOTH` 等联网/敏感权限 |

---

## 5. 系统架构与工程目录规范

### 5.1 分层架构
- **ArkTS / ArkUI 层（Stage 模型）**：负责应用生命周期、游戏库展示与管理、`DocumentViewPicker` 授权与 URI 持久化、模拟页面 `XComponent` 容器、虚拟手柄浮层、游戏内悬浮菜单、独立设置页（含存档打包导出）与「关于」页。
- **N-API 胶水层（`libentry.so`）**：作为 ArkTS 与 C++ 核心之间的唯一通信边界，暴露精简、类型安全的异步/同步控制接口（加载 ROM `fd`、CIA 头部解析/异步安装进度/卸载、启停/暂停/重置模拟线程、存取即时存档、输入事件注入、图形后端/分辨率/布局配置、FPS 采样回调）。
- **C++ 核心层（`third_party/azahar` Submodule）**：锁定 `2127.1.1`，通过 CMake 覆写关闭桌面前端（Qt/SDL2）、测试、联网（Web Service/Dedicated Room/Discord RPC）、第三方音频（Cubeb/OpenAL/libusb）和 Dynarmic JIT；在独立的模拟工作线程运行主循环，与 UI 主线程严格解耦。
- **鸿蒙原生平台适配模块**：
  - `ohos_window`：封装 `OHNativeWindow*`，实现 `Frontend::EmuWindow` 接口，对接 `VK_OHOS_surface`（Vulkan）和 EGL（GLES 3.2）。
  - `ohaudio_sink`：基于 `OH_AudioStreamBuilder` 实现 `AudioCore::Sink`。
  - `ohos_input`：聚合虚拟按键状态、下屏归一化触摸坐标与 Game Controller Kit C API 事件。

### 5.2 目标目录结构
```text
azahar-ohos/
├── PRD.md                            # 产品需求文档（单一事实来源）
├── .gitignore
├── third_party/
│   └── azahar/                       # Git Submodule，锁定 tag 2127.1.1
├── AppScope/
│   └── app.json5                     # bundleName: com.hachi.surong（桌面名：素荣）
└── entry/
    ├── build-profile.json5           # DevEco Studio 26.0.1 / arm64-v8a / Release -O3 / c++_shared / ThinLTO
    └── src/main/
        ├── module.json5              # deviceTypes: ["phone"]，仅声明 2 项静默权限 FILE_ACCESS_PERSIST 与 VIBRATE
        ├── cpp/
        │   ├── CMakeLists.txt        # 顶层裁剪开关 + C++20 + musl 适配 + 引入 submodule
        │   ├── napi_init.cpp         # N-API 桥接入口
        │   ├── core_host/            # 模拟线程调度、OHNativeWindow/EmuWindow 适配、ROM 解析与 CIA 安装器
        │   ├── audio/                # OHAudio Sink 实现
        │   ├── input/                # 虚拟输入、触摸映射与 Game Controller Kit 适配
        │   └── types/libentry/       # Index.d.ts 类型声明（绑定 libentry.so）
        ├── resources/
        │   └── rawfile/cheats/       # 内置离线 3DS 作弊码库（3ds.json）与中文译名映射表（3ds_zh.json）
        └── ets/
            ├── entryability/         # 沙箱目录初始化、横竖屏与沉浸式控制
            ├── pages/                # Index（游戏库）、EmulationPage、SettingsPage、AboutPage
            ├── components/           # VirtualPad、InGameMenu、FpsOverlay、CiaInstallSheet 等
            ├── store/                # 游戏记录与设置持久化（Preferences）
            └── utils/                # ROM 选择与 fd 管理、CIA 安装流、作弊码库管理、存档导出工具、安全区工具
```

### 5.3 CMake 裁剪与编译基线
- **语言标准、ABI 与共享库名**：在顶层 `CMakeLists.txt` 显式锁定 `C++20`（`set(CMAKE_CXX_STANDARD 20)`、`set(CMAKE_CXX_STANDARD_REQUIRED ON)`），`entry/build-profile.json5` 仅保留 `arm64-v8a`（`cppFlags` 保持空字符串，不注入冲突的 `-std=`）；原生共享库统一沿用 DevEco Studio `26.0.1` 模板生成的 `libentry.so`。
- **必须关闭（经 `2127.1.1` 实查校准）**：`ENABLE_QT`、`ENABLE_QT_TRANSLATION`、`ENABLE_QT_UPDATE_CHECKER`、`ENABLE_SDL2`、`ENABLE_TESTS`、`ENABLE_WEB_SERVICE`、`ENABLE_ROOM`、`ENABLE_ROOM_STANDALONE`、`ENABLE_DISCORD_RPC`、`ENABLE_CUBEB`、`ENABLE_OPENAL`、`ENABLE_LIBUSB`、`ENABLE_SCRIPTING`、`ENABLE_SCRIPTING_SYNC`、`ENABLE_FREECAM`、`ENABLE_GDBSTUB`、`ENABLE_FFMPEG`、`ENABLE_SOFTWARE_RENDERER`、`ENABLE_LIBRETRO`、`ENABLE_MICROPROFILE`、`CITRA_WARNINGS_AS_ERRORS`。
- **零 JIT / FastInterp 与必须开启项**：开启 `ENABLE_GENERIC=ON`（从 CMake 构建图彻底剔除 `dynarmic`、`oaknut` 与 `xbyak` JIT 编译，同时 Clang 非 MSVC 自动启用 `HAVE_FASTINTERP` 软件解释器，ARM64 NEON 仍基于 `__aarch64__` 生效）、`ENABLE_VULKAN=ON`、`ENABLE_OPENGL=ON`（Azahar `2127.1.1` 无独立 `ENABLE_GLES` 开关，由 `ENABLE_OPENGL` 统一编译并在运行时通过 `Settings::values.use_gles = true` 启用 OpenGL ES 3.2）、`USE_SYSTEM_LIBS=OFF`。
- **musl 与性能优化**：全局定义 `__OHOS__`、`OHOS_PLATFORM`（供 `<EGL/eglplatform.h>` 识别 `OHNativeWindow*`）与 `VK_USE_PLATFORM_OHOS`（鸿蒙 NDK `<vulkan/vulkan.h>` 实际平台宏名，兼定义 `VK_USE_PLATFORM_OHOS_KHR` 保持兼容）；Release 模式开启 `-O3 -DNDEBUG`，并针对解释器核心启用 `-flto=thin`（Phase 1 已在 BiSheng Clang 15.0.4 + `ld.lld` 下实测通过）。

---

## 6. 功能需求详述

### FR-01 游戏库与本地文件管理
1. **ROM 导入与 CIA 安装**：通过系统 `DocumentViewPicker` 统一选择本地未加密 `.3ds` / `.cci` / `.zcci` / `.cxi` / `.zcxi` / `.3dsx` / `.z3dsx` 文件或 `.cia` / `.zcia` / `.bcia` 安装包，多选时按扩展名自动分流：
   - **普通 ROM（`.3ds` / `.cci` / `.zcci` / `.cxi` / `.zcxi` / `.3dsx` / `.z3dsx`）**：启动游戏时通过 `fd` 透传给 C++ 层随机读取（Z3DS 压缩格式 `.zcci`/`.zcxi`/`.z3dsx` 通过上游 `Z3DSReadIOFile` 按帧随机解压），**不将大体积 ROM 拷贝进应用沙箱**；详情底栏与搜索索引如实展示 `ZCCI` / `ZCXI` / `Z3DSX` 格式标签，并保留压缩文件实际磁盘体积展示。
     - **API 20 URI 权限持久化策略（静默权限 + 能力检测降级）**：经真机实测（HarmonyOS 7.0.0 / API 26，兼容 API 20 基线），在 `module.json5` 中仅声明 API 12+ 静默普通权限 `ohos.permission.FILE_ACCESS_PERSIST`（`system_grant`，无运行时弹窗，不赋予任意目录读写权）后，`canIUse('SystemCapability.FileManagement.AppFileService.FolderAuthorization')` 返回 `true`，杀进程冷启动后 `fileShare.activatePermission` 返回 `code=0`，可直接免重定位打开外置 ROM（如 `ALBW.3ds`）。
       - 代码中必须对所有 `fileShare.checkPersistentPermission` / `persistPermission` / `activatePermission` / `revokePermission` / `deactivatePermission` 调用加 `canIUse('SystemCapability.FileManagement.AppFileService.FolderAuthorization')` 系统能力保护。
       - 若个别 API 20 机型不支持该能力（返回 `false` 或抛 `801`）、或原文件被移动/删除/权限被回收导致 `fs.openSync` 失败，仍保留完整优雅降级逻辑：标记 `uriInvalid = true` 并引导用户一键「重新定位」或「移除记录」。
   - **CIA 安装包（`.cia` / `.zcia` / `.bcia`，`v1.0.15` 新增）**：
     - **统一入口**：复用主界面右下角「+」按钮与「选项 → 添加应用」（同步在文案中明确包含 `.cia` 安装包说明），不新增独立入口。
     - **零拷贝校验与空间预检**：扩展 `third_party/azahar` 的 OHOS `fd://` 白名单支持 `.cia`/`.zcia`/`.bcia`，直接读取 picker 句柄执行 `inspectCia`（覆盖单包、压缩 ZCIA 与 `.bcia` 合集包内各 NCCH 加密检测），提取 Title ID、类型（游戏本体/试玩、更新补丁、DLC、其他）、版本、安装后占用体积与 SMDH 图标；通过 `statfs.getFreeSize`（`@since 9`）校验设备剩余空间不少于所需空间的 `1.1×`，不足或已加密时明确拦截并提示原因。
     - **异步安装与真实进度**：确认后通过 `CiaInstallSheet`（解析中 → 确认 → 安装中 → 结果明细四阶段）调用异步 N-API `installCia`（`Service::AM::InstallCIA` + 节流 `napi_threadsafe_function` 进度回调）写入内置虚拟 SD 卡 / NAND；安装期间保持屏幕常亮、拦截返回键与下拉误关，并与模拟线程严格互斥（模拟运行中拒绝安装，安装中禁止启动模拟）。
     - **分类入库与启动按需校验**：游戏本体（`00040000`）与试玩（`00040002`）安装后自动解析 `.app` 路径与元数据并加入应用列表（`GameEntry.installedTitleId`，同 Title ID 重装自动覆盖更新）；更新补丁（`0004000E`）与 DLC（`0004008C`）安装后在结果页提示启动对应游戏本体时自动生效。不做应用启动期扫描，仅在点击启动已安装 CIA 时按需校验沙箱 `.app` 是否存在（内容文件名变化自动重定位，缺失则弹窗提示重装或移除记录）。
2. **元数据解析与展示**：从 ROM 头部或已安装 `.app` 提取应用图标（如有；缺失时使用 `no_icon.png` 占位图）、游戏名称、发行商与区域（`regions`，并对存量已索引记录支持后台自动回填）；主列表采用 Android 风格 `1vp` 描边卡片展示跑马灯单行标题、发行商与区域，长按呼出 Material 3 游戏详情底栏查看 Title ID、文件名、体积（已安装 CIA 标注 `CIA（已安装）` 并隐藏「重新定位」按钮）与执行游玩/重新定位/移除或卸载等操作；若原文件授权失效或已安装内容缺失则给予清晰状态提示。
3. **三栏导航与列表管理**：采用三栏底部导航（`应用` / `搜索` / `选项`，仅选中项显示胶囊背景与标签，非全屏窗口下保持 80vp 上下对称留白）：`应用` 页支持下拉刷新、点击直启及右下角默认开启的 `+` 悬浮导入按钮（FAB，空列表时居中展示引导说明，不重复放置导入按钮）；`搜索` 页提供胶囊搜索框与最近游玩/最近添加/名称排序筛选；`选项` 页顶部展示「素荣」独立图标并提供设置、添加应用（支持直读 ROM 与安装 `.cia`）与关于页入口（主题配色与存档数据管理统一收口于设置页）。移除普通 ROM 记录**仅删除列表引用，不删除用户磁盘原文件**；移除已安装 CIA 时弹出三选项对话框，询问用户选择**「卸载并释放空间」**（调用 `UninstallProgram` 清理应用及其关联更新/DLC 的 `content/` 目录，**保留 `data/` 游戏存档**）或**「仅移除记录」**（保留已安装内容与存档）。
4. **用户数据与存档管理（`v1.0.17` 升级）**：不新增任何敏感/受限权限，优先通过 `DocumentViewPicker.save({ pickerMode: DocumentPickerMode.DOWNLOAD })` 一键免选路径将模拟器用户数据目录（`sdmc/`、`nand/`、`states/`、`log/surong_log.txt`、`shaders/`、`config/`、`sysdata/`、`cheats/`、`load/`、`dump/`）挂载至公共存储 **`我的手机/Download/素荣`**（底层 `Download/com.hachi.surong/`），卸载重装保留用户存档与日志并支持在系统「文件管理」直接导出/管理；配合 `FILE_ACCESS_PERSIST` 持久化与 C++ 原生 POSIX 探针校验，冷启动优先免交互直连，若授权不可用或设备受限则自动安全降级至应用沙箱 `/files/surong/`；应用图标缓存（`cacheDir/rom_icons/`）与 ArkData Preferences 仍留在沙箱。设置页同步保留 `.zip` 一键打包导出备份能力。
5. **空状态引导**：参考 HarmonyOS-Design 空状态规范，仅提示用户点击导入本地合法备份文件，**严禁内置任何第三方 ROM 下载站链接或获取指引**。

### FR-02 模拟运行与图形渲染
1. **运行生命周期**：进入模拟页面自动开启沉浸式全屏；支持应用切后台自动暂停模拟与音频输出、回前台平滑恢复（或按用户确认继续）；退出前安全停止工作线程、刷新存档数据并释放 `OHNativeWindow` / OHAudio 资源，防止退出崩溃或存档损坏。
2. **渲染后端切换**：支持 **Vulkan**（默认）与 **OpenGL ES 3.2** 切换；若初始化 Vulkan 失败，应提示用户并支持回退至 GLES 3.2。
3. **分辨率与核心策略**：
   - 支持内部分辨率 `1x`（默认，优先保证 FastInterp 帧率与温控）与 `2x` 切换。
   - **CECD 默认锁定 HLE 模式**（规避 Azahar `2127` 社区反馈的 FastInterp 下 CECD LLE 导致帧率骤降至个位数的问题），首版屏蔽实验性 LLE 切换入口。
4. **性能监控浮窗（可选开关）**：支持在右上角轻量显示渲染后端简称与实时帧率（`VK` / `GL` + FPS，不显示百分比）。竖屏下浮窗优先显示在顶部状态栏安全区黑带内并垂直居中，避免遮挡游戏画面，同时额外水平内缩以避开屏幕圆角；黑带不足或横屏时回退为贴安全区边缘。游戏内不展示额外悬浮设置按钮，统一通过系统侧滑返回手势呼出左侧抽屉菜单。
5. **异步着色器编译（Async Shaders，可选开关）**：开启后 Vulkan 后端将新管线放入后台线程编译、当帧跳过未就绪的绘制，消除首次触发新场景/特效时的同步编译卡顿（代价为首次出现时可能有极短暂的画面缺失/闪烁）。`v1.0.8` 默认 **关闭**（便于真机前后对比，验证无花屏后再评估调整默认值）。上游 `RasterizerVulkan` 仅在构造时读取该设置，因此切换后需 **重启游戏生效**。**GLES 安全回退**：上游 OpenGL ES 渲染器不消费该设置，且为避免未经验证的共享 EGL 上下文路径，GLES 后端下核心层强制保持 `async_shader_compilation = false`，该开关仅对 Vulkan 生效。

### FR-03 音频输出
1. 通过鸿蒙 NDK **OHAudio** 实现低延迟音频流输出，支持在设置及游戏内悬浮菜单快捷静音/取消静音。
2. 正确处理系统音频焦点中断（如来电、闹钟、切换音乐）与耳麦插拔事件，恢复后无持续爆音或线程死锁。

### FR-04 双屏布局与操控输入
1. **屏幕布局**：
   - **竖屏模式**：默认上下排列（上屏为主、下屏居中适配），虚拟手柄置于下屏下方或按用户偏好半透明叠加，保证下屏可完整触摸。
   - **横屏模式**：支持两种预设——「左右并排（主大副小）」与「单屏聚焦（带快速切换按钮）」。
   - **安全区避让**：严格避让手机刘海/挖孔与底部手势导航条，避免画面关键区或按键被遮挡。
2. **下屏触控映射**：下屏显示区域内的按压、拖动与抬起事件按准确比例映射到 3DS 触摸屏坐标，在布局切换及横竖屏旋转后坐标映射保持一致。
3. **虚拟手柄浮层**：
   - 采用半透明深色玻璃描边风格（Circle Pad 摇杆、十字键 D-Pad、彩色描边 A/B/X/Y、L/R/ZL/ZR、Start/Select/Home 及「模拟吹气（Blow）」胶囊快捷键）。
   - 支持调整按键不透明度、开启/关闭触感反馈（轻震动）、手动显示/隐藏虚拟浮层。
4. **物理手柄支持（`v1.0.19` 增强）**：
   - 实查确认 Game Controller Kit C API（`libohgame_controller.z.so`）核心符号为 `@since 21`；工程采用运行时 `dlopen`/`dlsym` 动态加载 `@since 21` 基础接口与可选 `@since 26.0.1` 非标准按键监听（`OH_GamePad_ButtonNonstandard_*`、`GetVendor`），并辅以 ArkUI `KeyEvent` 兜底转发与去重机制，支持主流蓝牙/USB 手柄即连即用，API 20~25 机型优雅降级不崩溃且 `libentry.so` 保持 100% API 20 动态依赖兼容。
   - 检测到手柄连接并有输入时，自动隐藏虚拟手柄浮层（支持在菜单手动重新打开）；提供 1 对 1 独占式键位映射界面（为同一 3DS 虚拟按键绑定新实体键时自动释放原实体键），支持同时通过 ArkUI `KeyEvent` 与原生状态捕获标准键、非标准键及模拟扳机。
   - 针对当前鸿蒙系统下 Switch Pro（`0x057E:0x2009` / `Pro Controller`，含八位堂 Switch 模式）存在的默认键位错位及物理右肩键 `R` 与 `Home` 同报 `2313` 的系统层冲突，内置自动识别默认 Profile（未自定义映射时自动套用修正表，并将独立截图键映射为 3DS `Home`，UI 按键标签同步显示 Switch Pro 键名）；在设置页提供开关「修复华为 Switch Pro 手柄默认映射」（默认开启），供后续华为系统修复后手动关闭恢复标准映射。

### FR-05 游戏内侧边抽屉菜单与即时存档
1. 提供不遮挡主要视角的快捷呼出按钮（及系统侧滑返回拦截打开抽屉，防误触直接退出丢进度）；菜单采用与 Android 版一致的**左侧滑出 Material 3 抽屉**（顶部展示游戏图标与标题，退出游戏前二次确认）。
2. 菜单项对齐 Android `menu_in_game.xml` 分组并保持精简：
   - **继续模拟** / **暂停模拟** / **重启游戏** / **退出游戏**
   - **即时存档（Save States）**：1.0 版先开放 **2 个快捷槽位**（槽位 1 ~ 2），后续升级 Pro 版支持更多槽位；支持在抽屉内展开或切换查看时间戳、一键保存/读取/删除，覆盖已有槽位前提供确认提示。
   - **作弊码（Cheats，`v1.0.22` 新增）**：置于「即时存档」下方，点击后在抽屉内平滑切入二级视图（与「手柄键位映射」交互一致）：
     - **离线内置库与双语显示**：内置 `FlagBrew/Sharkive` 离线 3DS 数据库（`rawfile/cheats/3ds.json`，GPLv3）与独立中文译名映射表（`rawfile/cheats/3ds_zh.json`），首次打开时懒加载并按当前运行游戏的 16 位大写 Title ID 自动匹配；**系统语言为中文时**，主标题显示中文译名并保留英文原名作次级副标题（防止术语歧义，同时支持中英文搜索）；**系统语言为英文或其他非中文语言时**，直接使用原版英文名。
     - **按需同步与实时生效**：内置库条目默认仅在展示层与 `Cheats::CheatEngine` 合并，用户开启某条内置作弊码时才写入引擎并持久化至用户数据目录 `cheats/<TitleID>.txt`（避免向磁盘写入大量未启用条目），游戏运行期间即时生效；已存在于 `cheats/<TitleID>.txt` 中的作弊码（含用户从外部放入的文件）自动加载展示。
     - **管理能力**：支持关键词搜索、全部 / 已启用筛选、一键「全部关闭」，以及手动「+ 添加」/ 编辑 / 删除自定义 Gateway / Action Replay 格式作弊码（校验每行 17 字符 `XXXXXXXX YYYYYYYY` 格式）。
   - **快捷操作与操控覆盖层**：双屏布局切换、主副屏互换、虚拟按键显隐与不透明度、触感反馈、手柄键位映射子面板、音频静音、显示/隐藏 FPS 性能浮层、渲染后端与异步着色器编译开关（持久化，重启游戏后生效，GLES 下注明仅对 Vulkan 生效）。

### FR-06 设置页与关于页
采用与 Android 版一致的 Material 3 纯平 `surface` 背景、顶部返回栏、主题色分类小标题、纯平列表项（单选弹窗 + Switch 开关）与分割线版式，仅保留高频项并与游戏内菜单共用同一份持久化数据源：
- **系统（`v1.0.21` 新增，对齐 Android 个人资料设置）**：
  - **模拟区域（Region）**：支持「自动选择（默认，`-1`）」及日本（JPN）、美国（USA）、欧洲（EUR）、澳大利亚（AUS）、中国（CHN）、韩国（KOR）、中国台湾（TWN），持久化于 `ControlPreferencesStore` 并在启动前同步至 `Settings::values.region_value`。
  - **解除区域锁（应用全区补丁）**：默认开启，持久化于 `ControlPreferencesStore` 并同步至 `Settings::values.apply_region_free_patch`，自动为已安装应用的 SMDH 区域掩码打全区补丁。
  - **国家/地区**：覆盖 3DS 全量 133 个合法国家/地区代码（默认美国 `49`），提供带搜索过滤与常用地区置顶的 Material 3 选择弹窗；直接通过 N-API 读写当前生效 `nand/` 下的 3DS 系统配置存档（`Service::CFG::Module`），与所选模拟区域或 `SecureInfo_A` 不匹配时弹出兼容提示，切换公共/沙箱存储目录后自动重新读取。
  - **系统语言**：覆盖 3DS 全量 12 种系统语言（默认英语 `1`，含简体中文、繁体中文、日语等），直接通过 N-API 读写 `nand/` 系统配置存档（`Service::CFG::Module`），下次启动游戏生效。
- **图形**：图形 API（Vulkan / OpenGL ES 3.2）、内部分辨率（1x / 2x）、运行速度限制开关（映射上游 `frame_limit` 100% / 0%）、启用 SPIR-V 着色器（默认开启）、禁用 SPIR-V 优化器（默认开启）、磁盘着色器缓存（默认开启）、异步着色器编译（仅对 Vulkan 生效）、显示性能浮层。
- **音频**：启用音频（总开关，与游戏内静音状态双向同步）。
- **操控与显示**：默认屏幕布局偏好（自动 / 竖屏上下 / 横屏并排 / 横屏单屏聚焦）、虚拟按键不透明度（25% ~ 90%）、触感反馈、连接手柄自动隐藏虚拟按键、修复华为 Switch Pro 手柄默认映射（默认开启，说明因按键冲突将截图键映射为 Home 键，后续系统修复后可关闭）。
- **外观主题（`ThemeStore`）**：支持复用上游 `citra_colors.xml` 的 Material 3 多套主题色（默认经典蓝，可选绿、青、红、橙、紫、粉、灰）并自适应系统浅/深色模式。
- **数据管理**：展示当前生效的数据存储目录（默认公共存储 **`我的手机/Download/素荣`**，降级至沙箱时支持一键重试启用公共目录）、目录概览（`sdmc/`、`nand/`、`states/` 与 `log/` 路径及文件/体积统计）、`.zip` 打包导出备份（默认命名 `surong_saves_YYYYMMDD_HHMMSS.zip`，经系统 `DocumentViewPicker.save()` 导出至用户自选公共目录，无需新增权限）、清空本地游戏库索引（二次确认，同步释放持久化 URI 授权并清理图标缓存，不删用户原文件）。
- **关于与合规（`AboutPage`）**：采用居中图标 + 分割线条目排版；动态读取应用版本号、纯离线单机合规说明（无网络权限，不收集/存储/上传个人信息；隐私政策统一使用华为 AGC 上架流程提供的标准托管隐私声明，应用内不重复做首次启动弹窗）、非官方移植声明（明确标注「素荣（`com.hachi.surong`）」与上游 Azahar 官方团队无隶属关系）、开源许可声明（明确基于 Azahar `2127.1.1` 与 GPLv3+ 协议）、核心开源依赖致谢，并提供「查看代码」按钮通过系统 `openLink` 交由系统浏览器访问衍生项目源码仓库（`https://github.com/hrzhu/Azahar-ohos`，应用自身不申请网络权限）。

> **隐私合规边界说明（v1.0.9 修订）**：已移除原 `FR-07`（应用内首次启动离线隐私弹窗）及 `rawfile/privacy.html`、`PrivacyDialog` 规划。应用隐私政策由华为 AppGallery Connect 商店标准托管服务统一提供与呈现，应用内仅在「关于」页保留离线单机合规声明。

---

## 7. 非功能性需求

| 类别 | 要求说明 |
| :--- | :--- |
| **性能基线** | 开启 `-O3` + ThinLTO（已在 BiSheng Clang 15.0.4 + `ld.lld` 实测通过）；多数轻量及中等负载 3DS 游戏/Homebrew 在 API 20~26 主流麒麟真机 `1x` 分辨率下有望获得相对流畅的可玩体验，避免因解释器循环未优化造成明显掉帧。 |
| **稳定性与内存** | 模拟核心运行于独立线程，UI 保持响应；连续运行、横竖屏旋转、切前后台、重复进出游戏 10 次以上无内存泄漏式闪退或句柄泄漏。 |
| **热管理与功耗** | FastInterp 较 JIT CPU 负载更高，默认采用 `1x` 分辨率并开启帧率限制，减少无意义的空转耗电与过热降频。 |
| **视觉与交互体验** | 完整适配浅色/深色模式、字体缩放安全布局与安全区避让；页面层级与间距符合 HarmonyOS-Design。 |
| **权限与安全** | `module.json5` **有且仅声明 2 项**系统静默普通权限（`system_grant`，无运行时弹窗）：`ohos.permission.FILE_ACCESS_PERSIST`（持久化用户主动选取的 ROM URI）与 `ohos.permission.VIBRATE`（`FR-04` 虚拟手柄触感反馈）；严禁声明 `ohos.permission.INTERNET`、`CAMERA`、`MICROPHONE`、`LOCATION`、`BLUETOOTH` 或任何存储/媒体危险权限；无任何埋点、第三方广告 SDK 或热更新代码。 |
| **开源与商店合规** | 严格遵循 GPLv3+ 义务（公开发布包时同步提供对应衍生源码获取方式）；应用名（`素荣`）、包名（`com.hachi.surong`）、图标与用户侧文案避免冒用或混淆上游 `Azahar` 品牌，并在「关于」页明确声明非官方移植属性；应用内零商业 ROM/BIOS/密钥；上架截图与演示素材仅使用开源自制程序（Homebrew）。 |

---

## 8. 已知风险与规避预案

| 风险项 | 风险等级 | 影响 | 规避与降级预案 |
| :--- | :---: | :--- | :--- |
| **麒麟 Maleoon GPU 驱动兼容问题** | 高 | Vulkan 渲染花屏、闪退或着色器编译失败 | Phase 1 真机实测 Vulkan 与 OpenGL ES 3.2 均已跑通商业游戏片头且无明显驱动异常，维持默认 Vulkan；保留一键切换开关及初始化失败自动回退提示。 |
| **FastInterp 在重负载 3D 游戏下帧率不足/发热** | 中高 | 部分大型游戏掉帧或降频 | 默认锁定 `1x` 分辨率、CECD HLE、开启 `-O3` 与 `-flto=thin`（已在 BiSheng Clang 15.0.4 + `ld.lld` 实测通过）。 |
| **`ENABLE_FFMPEG=OFF` 过场视频解码缺失** | 低~中 | 个别依赖 MVD 视频模块或特定 FFmpeg 解码路径的商业游戏可能出现过场动画跳过、黑屏或解码异常 | v1.0 维持 `ENABLE_FFMPEG=OFF` 以精简依赖并规避编解码专利风险；后续排查商业游戏音画表现异常时，需注意区分 MVD/FFmpeg 解码缺失与 `OHAudio` 音频输出问题。 |
| **着色器首次编译卡顿 / 异步编译副作用** | 中 | 关闭异步编译时 Vulkan 首次触发新特效出现单秒级掉帧；开启后首次出现的特效可能短暂缺失或闪烁，GLES 误开异步编译可能因共享上下文问题崩溃 | 提供「异步着色器编译」开关（默认关闭，重启游戏生效）并保留磁盘着色器缓存（`use_disk_shader_cache`）以降低二次进入的编译量；GLES 后端核心层强制关闭异步编译，开关仅对 Vulkan 生效；真机验证无花屏后再评估默认开启。 |
| **musl libc 与 Android 假设差异** | 中 | `2127.1.1` 及内置依赖在鸿蒙 NDK 下编译报错 | Phase 1 专门梳理 `#ifdef __ANDROID__` / `#ifdef __OHOS__` 差异与缺失头文件，尽量不直接改动无关上游逻辑。 |
| **断网审核驳回** | 中 | 启动检测网络或外链跳转报错 | 隐私政策统一使用华为 AGC 标准托管服务；应用内「关于」页「查看代码」仅在用户主动点击时通过系统 `openLink` 交由系统浏览器打开，无网络或拉起失败时优雅降级为复制到剪贴板，应用自身零 `INTERNET` 权限；彻底移除网络初始化与联网检查逻辑；提审前在**飞行模式**完成全链路验证。 |
| **API 20 向后兼容性误用** | 中 | 在 API 26 真机跑通但低版本 API 20 闪退 | 严格执行 `harmony-next.skills` 检查，所有新增系统 API 核对 `@since 20` 标记；高版本接口需加版本保护或替代方案。 |
| **软著与 GPLv3+ 合规边界** | 中 | 商店资质与开源义务冲突 | 提前确认华为 AGC 个人/企业主体上架所需的软著/版权材料要求，确保自身 UI/平台适配层原创性与 GPLv3+ 源码公开方案合规。 |

---

## 9. 分阶段开发里程碑与验收标准

> 每个 Phase 完成后需经真机验证通过再推进下一 Phase；**禁止跨阶段混提交**。

### Phase 1：NDK 交叉编译与最小真机画面跑通（高风险先行）
- **推荐模型**：Gemini 高推理主力档（`Gemini 4 Neon` / `Pro (High)`）。
- **前置动作**：核查本地 `harmony-next.skills` 与 `HarmonyOS-Design`；确认当前工程由 **DevEco Studio `26.0.1`** 手动创建的 `Native C++` 骨架（`entry` 模块、`Toolchain Default`）状态正常；初始化 Git、`.gitignore` 与 `third_party/azahar`（Tag `2127.1.1`）；提交本 `PRD.md`。
- **核心目标**：
  1. 在保留 DevEco Studio `26.0.1` 工程脚手架兼容性的前提下，完成 `build-profile.json5` 与顶层 `CMakeLists.txt` 裁剪（API 20、`arm64-v8a`、CMake 统一强制 `C++20`、无 JIT、FastInterp、无联网、无桌面前端/冗余音频）。
  2. 解决 musl libc 编译报错，产出可链接的原生共享库（`libentry.so`）。
  3. 编写最简 `ohos_window` 与 `XComponent` 测试页，加载内置或测试路径下的开源 `.3dsx` Homebrew 程序。
- **建议原子 Commit 拆分**：`docs(prd)` → `chore(git)` → `build(ndk)` → `fix(core)`（musl 适配）→ `feat(render)`（XComponent/EmuWindow 桥接）。
- **验收标准**：
  - DevEco Studio `26.0.1` 零错误 Sync 并构建出 Release/Debug HAP（`arm64-v8a`）。
  - HarmonyOS 真机（`hdc` 安装）打开后不闪退，能正常渲染开源 `.3dsx` 画面帧。
  - 明确记录 Vulkan 与 GLES 3.2 在当前真机上的实测可用性与基础帧率。
- **Phase 1 实测回填**：`-flto=thin` 已在 BiSheng Clang 15.0.4 + `ld.lld` 实测通过；Vulkan 与 OpenGL ES 3.2 双后端均在真机跑通 Homebrew 及商业游戏片头且无明显驱动异常，维持默认 Vulkan。

### Phase 2：音画与本地文件闭环（可玩原型）
- **推荐模型**：C++ 核心（OHAudio / 线程 / `fd`）用高推理主力档；基础游戏库列表 UI 切快跑档。
- **核心目标**：
  1. 接入 `OHAudio` 音频输出（含暂停/静音/前后台焦点恢复）。
  2. 实现 `DocumentViewPicker` 导入 ROM、持久化 URI 授权、`fd` 透传读取与基础游戏列表。
  3. 完善独立模拟线程的启停、暂停、恢复、重启与安全退出状态机，确保 `sdmc`/`nand` 原生存档读写正常。
- **建议原子 Commit 拆分**：`feat(audio)` → `feat(storage)`（picker/fd/持久化）→ `feat(core)`（线程生命周期与存档）→ `feat(ui)`（基础游戏库页面）。
- **验收标准**：
  - 可导入未加密测试 ROM（至少覆盖 `.3dsx` 与 `.3ds`/`.cci` 其一），音画基本同步、无持续爆音。
  - 切后台再回来可恢复运行；正常退出重进后游戏原生存档完整保留。
- **Phase 2 实测回填**：真机验收通过。OHAudio 低延迟音频输出、前后台暂停/恢复与焦点处理正常；`DocumentViewPicker` 导入、SMDH 图标与标题解析、`fd` 透传读取（零整包拷贝）、`ohos.permission.FILE_ACCESS_PERSIST` 静默持久化授权（杀进程冷启动免重定位启动外置 `.3ds` ROM）及沙箱 `sdmc/`/`nand/` 原生存档读写均已真机验证通过。

### Phase 3：双屏布局、操控体系与即时存档
- **推荐模型**：先用高推理主力档做 Game Controller Kit C API、触摸映射与即时存档接口；再切快跑档做双屏布局、虚拟浮层与悬浮菜单。
- **核心目标**：
  1. 参照 Azahar Android 架构与 `HarmonyOS-Design` 完成竖屏/横屏双屏布局与安全区避让。
  2. 完成下屏触控坐标精准映射与虚拟手柄浮层（含「模拟吹气」快捷键、透明度调节、震动反馈、隐藏开关）。
  3. 通过运行时 `dlopen`/`dlsym` 接入 Game Controller Kit C API（`@since 21`，API 20 优雅降级）物理手柄与自动隐藏虚拟按键逻辑。
  4. 完成游戏内悬浮菜单、侧滑返回防误触确认与 2 槽位即时存档（v1.0 开放 2 个快捷槽位）。
- **建议原子 Commit 拆分**：`feat(input)`（触摸映射与虚拟按键）→ `feat(input)`（Game Controller Kit）→ `feat(ui)`（双屏布局与安全区）→ `feat(save)`（即时存档槽位）→ `feat(ui)`（游戏内悬浮菜单）。
- **验收标准**：
  - 所有 3DS 按键与下屏触控响应准确；竖屏/横屏动态旋转无画面异常拉伸或崩溃。
  - 外接蓝牙手柄可正常映射并触发自动隐藏虚拟浮层；即时存档存取与重启恢复正常。
- **Phase 3 实测回填**：真机验收通过。竖屏上下/横屏并排/单屏聚焦双屏布局与状态栏安全区/屏幕圆角避让表现正常；下屏触控坐标映射与多点触控虚拟手柄（含离线吹气键、不透明度与轻震动反馈）响应准确；Game Controller Kit 运行时动态加载（API 21+ 物理手柄即连即用与自动隐藏虚拟按键，API 20 优雅降级）、2 槽位即时存档及游戏内悬浮菜单均已实测通过；Vulkan 异步着色器编译开关（重启生效、GLES 强制关闭安全回退）及 GLES 固定几何着色器顶点拉伸修复亦已在真机验收通过。

### Phase 4：独立设置页、存档导出、关于页与上架前合规回归
- **推荐模型**：快跑档为主；回归若遇原生闪退/内存泄漏再切回高推理主力档。
- **核心目标**：
  1. 补齐内部分辨率（1x / 2x）与帧率限制开关的 C++ / N-API 桥接，统一配置持久化数据源并在启动核心前一次性回放。
  2. 完成独立设置页（图形、音频、操控与显示、数据管理与沙箱存档 `.zip` 打包导出、清空游戏库索引）及主页原生入口。
  3. 完成「关于」页（动态版本号、离线单机合规说明、Azahar `2127.1.1` / GPLv3+ 开源声明与依赖致谢，不做应用内首次启动隐私弹窗）。
  4. 完善全应用深浅色模式、避让区、空状态与异常提示收口，完成 Release 构建、`module.json` 权限审计与 `libentry.so` W^X 审计。
- **建议原子 Commit 拆分**：`docs(prd)`（v1.0.9 修订与 Phase 2/3 回填）→ `feat(core)`（分辨率/帧率限制桥接与统一回放）→ `feat(ui)`（独立设置页与存档打包导出）→ `feat(ui)`（关于页与深浅色/异常收口）。
- **验收标准**：
  - 完整通过下方「上架前断网回归清单」。

---

## 10. 上架前断网回归清单（AGC 单机 APP 自检）

- [ ] **权限审计**：解压 Release `.app` / `.hap` 核查最终合并的 `module.json`，确认 `debug` 为 `false`、`minAPIVersion` 为 API 20（`60000020`），`requestPermissions` **有且仅有 2 项**静默普通权限 `ohos.permission.FILE_ACCESS_PERSIST` 与 `ohos.permission.VIBRATE`，且**不含** `INTERNET`、`CAMERA`、`MICROPHONE`、`LOCATION`、`BLUETOOTH` 或任何存储/媒体危险权限。
- [ ] **离线冷启动与隐私合规**：清空应用数据后开启**飞行模式**冷启动，确认直接进入游戏库空状态且无联网报错；进入「设置 → 关于与合规」，确认离线单机说明、动态版本号、Azahar `2127.1.1` 与 GPLv3+ 开源声明完整可读，点击「查看代码」在断网/无浏览器场景下优雅降级为复制链接且应用自身无联网请求；确认华为 AGC 控制台已配置标准托管隐私政策声明。
- [ ] **全流程单机验证**：纯断网状态下完成首次自动挂载公共目录（`我的手机/Download/素荣`）与冷启动持久化校验、ROM 导入与 `.cia` 安装（含游戏本体、更新补丁/DLC，验证实时进度、自动入库及移除时选择卸载释放空间且保留游戏存档）、启动游玩、虚拟按键/下屏触控、横竖屏切换、前后台切换、原生存档/即时存档存取与 `log/surong_log.txt` 落盘、游戏内作弊码（内置 Sharkive 库中英文自适应显示、搜索、开关实时生效、手动增删改与 `cheats/<TitleID>.txt` 持久化）、切换 Vulkan/GLES、调整 1x/2x 分辨率与帧率限制/异步着色器开关、设置重启保留及存档 `.zip` 导出至系统「文件管理」。
- [ ] **文件与异常健壮性**：验证导入损坏文件、加密 ROM/CIA、剩余空间不足时安装 CIA、取消文件选择器、原 ROM 文件被移走或已安装 CIA 内容缺失后再点击启动、无存档时点击导出及清空游戏库索引等边界场景，均给出友好中文提示且不崩溃。
- [ ] **品牌与非官方移植合规核查**：确认应用名（`素荣`）、包名（`com.hachi.surong`）、桌面图标与名称、首页/设置/菜单文案及导出存档文件名（`surong_saves_*.zip`）均不含 `Azahar` 品牌词且图标不与上游官方 Logo 混淆；「关于」页清晰声明非官方衍生移植属性并完整保留 GPLv3+ 上游署名与仓库地址。
- [ ] **合规素材与二进制核查**：确认应用内不含任何商业 ROM/BIOS/密钥、联网请求及外部下载链接；`libentry.so` 零 `RWE` 段且 `DT_NEEDED` 100% 兼容 API 20；商店截屏素材全部来自开源 Homebrew。