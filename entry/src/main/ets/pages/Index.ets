import { hilog } from '@kit.PerformanceAnalysisKit';
import azaharNapi, { RuntimeStats } from 'libentry.so';

const DOMAIN = 0xD001;
const TAG = 'AzaharUI';

const BACKEND_GLES: number = 1;
const BACKEND_VULKAN: number = 2;

const STATE_IDLE: number = 0;
const STATE_STARTING: number = 1;
const STATE_RUNNING: number = 2;
const STATE_STOPPING: number = 3;

class AzaharSurfaceController extends XComponentController {
  private readonly backendTag: string;
  private readonly onSyncCallback: () => void;

  constructor(backendTag: string, onSyncCallback: () => void) {
    super();
    this.backendTag = backendTag;
    this.onSyncCallback = onSyncCallback;
  }

  onSurfaceCreated(surfaceId: string): void {
    const rect: SurfaceRect = this.getXComponentSurfaceRect();
    const width: number = Math.max(1, Math.round(rect.surfaceWidth));
    const height: number = Math.max(1, Math.round(rect.surfaceHeight));
    hilog.info(DOMAIN, TAG, '[%{public}s] onSurfaceCreated id=%{public}s %{public}dx%{public}d',
      this.backendTag, surfaceId, width, height);
    azaharNapi.onSurfaceCreated(surfaceId, width, height);
    this.onSyncCallback();
  }

  onSurfaceChanged(surfaceId: string, rect: SurfaceRect): void {
    const width: number = Math.max(1, Math.round(rect.surfaceWidth));
    const height: number = Math.max(1, Math.round(rect.surfaceHeight));
    hilog.info(DOMAIN, TAG, '[%{public}s] onSurfaceChanged id=%{public}s %{public}dx%{public}d',
      this.backendTag, surfaceId, width, height);
    azaharNapi.onSurfaceChanged(surfaceId, width, height);
    this.onSyncCallback();
  }

  onSurfaceDestroyed(surfaceId: string): void {
    hilog.info(DOMAIN, TAG, '[%{public}s] onSurfaceDestroyed id=%{public}s',
      this.backendTag, surfaceId);
    azaharNapi.onSurfaceDestroyed(surfaceId);
    this.onSyncCallback();
  }
}

@Entry
@Component
struct Index {
  @State romPath: string = '';
  @State romList: string[] = [];
  @State selectedRomIndex: number = 0;
  @State activeBackend: number = BACKEND_VULKAN;
  @State runnerState: number = STATE_IDLE;
  @State surfaceReady: boolean = false;
  @State surfaceSizeText: string = '等待创建';
  @State statusText: string = '初始化中...';
  @State lastError: string = '';
  @State systemFps: number = 0;
  @State gameFps: number = 0;
  @State emulationSpeed: number = 0;

  private pollTimerId: number = -1;
  private vulkanSurfaceCtrl: AzaharSurfaceController =
    new AzaharSurfaceController('Vulkan', () => {
      this.refreshStats();
    });
  private glesSurfaceCtrl: AzaharSurfaceController =
    new AzaharSurfaceController('GLES3.2', () => {
      this.refreshStats();
    });

  aboutToAppear(): void {
    this.handleScanSandboxRom(true);
    this.refreshStats();
    this.pollTimerId = setInterval(() => {
      this.refreshStats();
    }, 500);
  }

  aboutToDisappear(): void {
    if (this.pollTimerId !== -1) {
      clearInterval(this.pollTimerId);
      this.pollTimerId = -1;
    }
    azaharNapi.stopEmulation();
  }

  private refreshStats(): void {
    const stats: RuntimeStats = azaharNapi.getRuntimeStats();
    this.runnerState = stats.state;
    this.surfaceReady = stats.surfaceReady;
    this.surfaceSizeText = stats.surfaceReady
      ? `${stats.surfaceWidth}x${stats.surfaceHeight}`
      : '未就绪';
    this.systemFps = stats.systemFps;
    this.gameFps = stats.gameFps;
    this.emulationSpeed = stats.emulationSpeed;
    this.statusText = stats.statusText;
    this.lastError = stats.lastError;
  }

  private isBusyTransition(): boolean {
    return this.runnerState === STATE_STARTING || this.runnerState === STATE_STOPPING;
  }

  private isRunning(): boolean {
    return this.runnerState === STATE_RUNNING || this.runnerState === STATE_STARTING;
  }

  private switchBackend(targetBackend: number): void {
    if (this.activeBackend === targetBackend || this.isBusyTransition()) {
      return;
    }
    const backendName: string = targetBackend === BACKEND_VULKAN ? 'Vulkan' : 'OpenGL ES 3.2';
    hilog.info(DOMAIN, TAG, 'Switching graphics backend to %{public}s', backendName);
    if (this.isRunning()) {
      azaharNapi.stopEmulation();
    }
    azaharNapi.setGraphicsBackend(targetBackend);
    this.activeBackend = targetBackend;
    this.refreshStats();
  }

  private handleStartOrStop(): void {
    if (this.isBusyTransition()) {
      return;
    }
    if (this.isRunning()) {
      hilog.info(DOMAIN, TAG, 'Stopping emulation requested by user');
      azaharNapi.stopEmulation();
      this.refreshStats();
      return;
    }
    const trimmedPath: string = this.romPath.trim();
    hilog.info(DOMAIN, TAG, 'Starting emulation: backend=%{public}d rom=%{public}s',
      this.activeBackend, trimmedPath);
    azaharNapi.startEmulation(trimmedPath);
    this.refreshStats();
  }

  private getFileName(fullPath: string): string {
    const lastSlash: number = fullPath.lastIndexOf('/');
    return lastSlash >= 0 ? fullPath.substring(lastSlash + 1) : fullPath;
  }

  private getRomSelectOptions(): SelectOption[] {
    return this.romList.map((item: string): SelectOption => {
      const option: SelectOption = { value: this.getFileName(item) };
      return option;
    });
  }

  private handleScanSandboxRom(isInitial: boolean = false): void {
    const scanned: string[] = azaharNapi.listTestRoms();
    this.romList = scanned;
    if (scanned.length > 0) {
      const existingIdx: number = this.romPath.length > 0 ? scanned.indexOf(this.romPath) : -1;
      if (existingIdx >= 0) {
        this.selectedRomIndex = existingIdx;
      } else {
        const storedDefault: string | undefined =
          isInitial ? AppStorage.get<string>('azahar_default_rom_path') : undefined;
        const defaultIdx: number = storedDefault !== undefined ? scanned.indexOf(storedDefault) : -1;
        this.selectedRomIndex = defaultIdx >= 0 ? defaultIdx : 0;
        this.romPath = scanned[this.selectedRomIndex];
      }
      hilog.info(DOMAIN, TAG, 'Scanned %{public}d ROM files (.3dsx/.cci), selected=%{public}s',
        scanned.length, this.romPath);
    } else {
      this.selectedRomIndex = 0;
      if (this.romPath.length === 0) {
        const storedPath: string | undefined = AppStorage.get<string>('azahar_default_rom_path');
        this.romPath = (storedPath !== undefined && storedPath.length > 0)
          ? storedPath
          : azaharNapi.resolveTestRomPath();
      }
      hilog.info(DOMAIN, TAG, 'No .3dsx/.cci files found in sandbox roms dir, fallback=%{public}s',
        this.romPath);
    }
  }

  build() {
    Column({ space: 8 }) {
      // Phase 1 Smoke Control & Telemetry Card
      Column({ space: 8 }) {
        Row() {
          Text('Azahar Phase 1 冒烟测试')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.smoke_text_primary'))
          Blank()
          Text('FastInterp · 无 JIT · CECD HLE')
            .fontSize(11)
            .fontColor($r('app.color.smoke_text_secondary'))
        }
        .width('100%')

        // Status & Real-time FPS Row
        Row({ space: 8 }) {
          Text(this.statusText)
            .fontSize(12)
            .fontColor($r('app.color.smoke_text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)

          Text(`FPS ${this.systemFps.toFixed(1)} / ${this.gameFps.toFixed(1)} (${this.emulationSpeed.toFixed(0)}%)`)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.smoke_accent'))
        }
        .width('100%')

        // Sandbox .3dsx Selector + Path Input + Auto-Scan
        if (this.romList.length > 0) {
          Row({ space: 8 }) {
            Select(this.getRomSelectOptions())
              .selected(this.selectedRomIndex)
              .value(this.getFileName(this.romList[this.selectedRomIndex] ?? this.romPath))
              .font({ size: 13, weight: FontWeight.Medium })
              .fontColor($r('app.color.smoke_text_primary'))
              .selectedOptionFont({ size: 13, weight: FontWeight.Bold })
              .optionFont({ size: 13 })
              .backgroundColor($r('app.color.smoke_input_bg'))
              .height(40)
              .layoutWeight(1)
              .enabled(!this.isRunning() && !this.isBusyTransition())
              .onSelect((index: number) => {
                if (index >= 0 && index < this.romList.length) {
                  this.selectedRomIndex = index;
                  this.romPath = this.romList[index];
                  hilog.info(DOMAIN, TAG, 'Selected .3dsx [%{public}d]: %{public}s',
                    index, this.romPath);
                }
              })

            Button(`扫描 (${this.romList.length})`)
              .type(ButtonType.Normal)
              .borderRadius(8)
              .height(40)
              .fontSize(12)
              .fontColor($r('app.color.smoke_text_primary'))
              .backgroundColor($r('app.color.smoke_input_bg'))
              .enabled(!this.isRunning() && !this.isBusyTransition())
              .onClick(() => {
                this.handleScanSandboxRom(false);
              })
          }
          .width('100%')
        } else {
          Row({ space: 8 }) {
            TextInput({ text: this.romPath, placeholder: '输入沙箱 .3dsx / .cci 路径' })
              .fontSize(12)
              .fontColor($r('app.color.smoke_text_primary'))
              .backgroundColor($r('app.color.smoke_input_bg'))
              .height(40)
              .layoutWeight(1)
              .enabled(!this.isRunning() && !this.isBusyTransition())
              .onChange((val: string) => {
                this.romPath = val;
              })

            Button('扫描沙箱')
              .type(ButtonType.Normal)
              .borderRadius(8)
              .height(40)
              .fontSize(12)
              .fontColor($r('app.color.smoke_text_primary'))
              .backgroundColor($r('app.color.smoke_input_bg'))
              .enabled(!this.isRunning() && !this.isBusyTransition())
              .onClick(() => {
                this.handleScanSandboxRom(false);
              })
          }
          .width('100%')
        }

        // Backend Switch (Vulkan / OpenGL ES 3.2) + Start/Stop Button
        Row({ space: 8 }) {
          Button('Vulkan')
            .type(ButtonType.Normal)
            .borderRadius(8)
            .height(40)
            .fontSize(13)
            .fontWeight(this.activeBackend === BACKEND_VULKAN ? FontWeight.Bold : FontWeight.Normal)
            .fontColor(this.activeBackend === BACKEND_VULKAN
              ? Color.White
              : $r('app.color.smoke_text_primary'))
            .backgroundColor(this.activeBackend === BACKEND_VULKAN
              ? $r('app.color.smoke_accent')
              : $r('app.color.smoke_input_bg'))
            .enabled(!this.isBusyTransition())
            .layoutWeight(1)
            .onClick(() => {
              this.switchBackend(BACKEND_VULKAN);
            })

          Button('OpenGL ES 3.2')
            .type(ButtonType.Normal)
            .borderRadius(8)
            .height(40)
            .fontSize(13)
            .fontWeight(this.activeBackend === BACKEND_GLES ? FontWeight.Bold : FontWeight.Normal)
            .fontColor(this.activeBackend === BACKEND_GLES
              ? Color.White
              : $r('app.color.smoke_text_primary'))
            .backgroundColor(this.activeBackend === BACKEND_GLES
              ? $r('app.color.smoke_accent')
              : $r('app.color.smoke_input_bg'))
            .enabled(!this.isBusyTransition())
            .layoutWeight(1)
            .onClick(() => {
              this.switchBackend(BACKEND_GLES);
            })

          Button(this.isRunning() ? '停止' : '启动')
            .type(ButtonType.Normal)
            .borderRadius(8)
            .height(40)
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
            .backgroundColor(this.isRunning()
              ? $r('app.color.smoke_danger')
              : $r('app.color.smoke_accent'))
            .enabled(!this.isBusyTransition() && (this.isRunning() || this.surfaceReady))
            .layoutWeight(1)
            .onClick(() => {
              this.handleStartOrStop();
            })
        }
        .width('100%')

        Text(`Surface: ${this.surfaceSizeText}  |  后端: ${this.activeBackend === BACKEND_VULKAN ? 'Vulkan (VK_OHOS_surface)' : 'OpenGL ES 3.2 (EGL)'}`)
          .fontSize(11)
          .fontColor($r('app.color.smoke_text_secondary'))
          .width('100%')

        if (this.lastError.length > 0) {
          Text(this.lastError)
            .fontSize(12)
            .fontColor($r('app.color.smoke_danger'))
            .backgroundColor($r('app.color.smoke_error_bg'))
            .padding(8)
            .borderRadius(6)
            .width('100%')
        }
      }
      .width('100%')
      .padding(12)
      .borderRadius(12)
      .backgroundColor($r('app.color.smoke_card_bg'))

      // Dual-Backend XComponent Render Viewport (recreates clean BufferQueue on backend switch)
      Stack() {
        if (this.activeBackend === BACKEND_VULKAN) {
          XComponent({
            type: XComponentType.SURFACE,
            controller: this.vulkanSurfaceCtrl
          })
            .id('azahar_xcomponent_vk')
            .width('100%')
            .height('100%')
        } else {
          XComponent({
            type: XComponentType.SURFACE,
            controller: this.glesSurfaceCtrl
          })
            .id('azahar_xcomponent_gles')
            .width('100%')
            .height('100%')
        }
      }
      .width('100%')
      .layoutWeight(1)
      .backgroundColor(Color.Black)
      .borderRadius(12)
      .clip(true)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .backgroundColor($r('app.color.smoke_page_bg'))
  }
}
