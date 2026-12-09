// VERA20k on HarmonyOS NEXT: phones, tablets and 2-in-1 / PC.
//
// NativeAbility (@ohos-rs/ability) loads libvera20k_ohos.so and drives the
// Rust side's winit event loop from this Ability's lifecycle. The page
// (pages/GamePage) is the full-window XComponent the engine renders into
// with Vulkan, with the touch overlay above it on phones and tablets.
// The bridge plugins below are the ones the winit OpenHarmony backend calls
// (window state, files, clipboard, URLs, permissions, process exit).
import { LazyPlugin, NativeAbility } from "@ohos-rs/ability";
import { AppControlPlugin } from "@ohos-rs/ability-plugin-app-control";
import { ClipboardPlugin } from "@ohos-rs/ability-plugin-clipboard";
import { FilesPlugin } from "@ohos-rs/ability-plugin-files";
import { PermissionPlugin } from "@ohos-rs/ability-plugin-permission";
import { UrlPlugin } from "@ohos-rs/ability-plugin-url";
import { WindowPlugin } from "@ohos-rs/ability-plugin-window";
import { deviceInfo } from "@kit.BasicServicesKit";
import { hilog } from "@kit.PerformanceAnalysisKit";
import window from "@ohos.window";

const DOMAIN = 0x5241;
const TAG = "VERA20k";

export default class EntryAbility extends NativeAbility {
  public moduleName: string = "vera20k_ohos";
  public defaultPage: boolean = false;
  public bridgePlugins = [
    new LazyPlugin(() => new AppControlPlugin()),
    new LazyPlugin(() => new WindowPlugin()),
    new LazyPlugin(() => new FilesPlugin()),
    new LazyPlugin(() => new ClipboardPlugin()),
    new LazyPlugin(() => new UrlPlugin()),
    new LazyPlugin(() => new PermissionPlugin()),
  ];

  protected override async loadWindowStageContent(windowStage: window.WindowStage): Promise<void> {
    const win = windowStage.getMainWindowSync();
    const type = deviceInfo.deviceType;
    hilog.info(DOMAIN, TAG, "device type %{public}s", type);
    try {
      win.setWindowBackgroundColor("#000000");
      win.setWindowKeepScreenOn(true);
      if (type === "2in1") {
        // PC / 2-in-1: a free window, maximized and immersive at start; the
        // engine re-lays out on every resize.
        await win.maximize(window.MaximizePresentation.ENTER_IMMERSIVE);
      } else {
        // Phone / tablet: full screen without status, navigation or gesture bars.
        await win.setWindowLayoutFullScreen(true);
        await win.setWindowSystemBarEnable([]);
        await win.setSpecificSystemBarEnabled("navigationIndicator", false);
      }
    } catch (error) {
      hilog.warn(DOMAIN, TAG, "immersive window setup: %{public}s", String(error));
    }
    await windowStage.loadContent("pages/GamePage", LocalStorage.getShared());
  }
}
