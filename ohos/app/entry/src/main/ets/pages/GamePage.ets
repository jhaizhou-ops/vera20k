// The game's one page: the engine's XComponent and, on phones and tablets,
// the touch overlay above it (hud/TouchHud.ets), as Android's activity lays
// TouchHud over its SurfaceView. A PC (2in1) plays with keyboard and mouse
// and the original sidebar, as the Windows game does.
import { DefaultXComponent, invokeNativeBackPressInterceptor } from "@ohos-rs/ability";
import { deviceInfo } from "@kit.BasicServicesKit";
import { TouchHud } from "../hud/TouchHud";
import { HudNative } from "../hud/HudNative";
import { ImportPicker } from "../platform/ImportPicker";
import { common } from "@kit.AbilityKit";
import { window } from "@kit.ArkUI";

const MODULE = "vera20k_ohos";

@Entry({ storage: LocalStorage.getShared() })
@Component
struct GamePage {
  // NativeAbility publishes its bridge session before the surface may render.
  @StorageProp("bridgeSessionId") bridgeSessionId: string = "";
  @State pageShown: boolean = true;
  private touchOverlay: boolean = deviceInfo.deviceType !== "2in1";
  private importPicker: ImportPicker = new ImportPicker();

  aboutToAppear(): void {
    // The overlay's dock position survives the next start (TouchHud's @StorageLink).
    PersistentStorage.persistProp("hudDockTop", false);
    this.importPicker.start(this.getUIContext().getHostContext() as common.Context);
  }

  /**
   * The cutout and rounded corner at the window's top-left, in screen pixels,
   * for the engine's message lane (util::display_insets), as Android reports
   * them.
   */
  private reportInsets(): void {
    try {
      const win = window.findWindow(this.getUIContext().getWindowName());
      const cutout = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT);
      const rect = win.getWindowProperties().windowRect;
      // A cutout on the left or top edge hides the corner.
      const left = cutout.leftRect.width > 0 ? cutout.leftRect.left + cutout.leftRect.width : 0;
      const top = cutout.topRect.height > 0 && cutout.topRect.left < rect.width / 3
        ? cutout.topRect.top + cutout.topRect.height : 0;
      // The phone's rounded corners hide about as much as a 24 vp arc.
      const corner = this.touchOverlay ? this.getUIContext().vp2px(24) : 0;
      HudNative.displayInsets(Math.max(left, corner), Math.max(top, 0));
    } catch (error) {
      // No insets: the message lane keeps its desktop place.
    }
  }

  aboutToDisappear(): void {
    this.importPicker.stop();
  }

  onPageShow(): void {
    this.pageShown = true;
  }

  onPageHide(): void {
    this.pageShown = false;
  }

  onBackPress(): boolean {
    return invokeNativeBackPressInterceptor(MODULE);
  }

  build() {
    Stack() {
      if (this.bridgeSessionId !== "") {
        DefaultXComponent({ moduleName: MODULE, windowId: 0 })
        if (this.touchOverlay) {
          TouchHud({ pageShown: this.pageShown })
        }
      }
    }
    .width("100%")
    .height("100%")
    .backgroundColor(Color.Black)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .onAreaChange(() => this.reportInsets())
    .onMouse((event: MouseEvent) => {
      if (event.action === MouseAction.Move || event.action === MouseAction.Press) {
        HudNative.cursor(event.x, event.y);
      }
    })
  }
}
