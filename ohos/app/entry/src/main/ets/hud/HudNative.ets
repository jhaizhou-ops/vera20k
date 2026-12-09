// The engine's side of the touch overlay (ohos/lib_main/src/touch_hud.rs),
// reached through the same libvera20k_ohos.so NativeAbility loads.
import { image } from "@kit.ImageKit";
import { hilog } from "@kit.PerformanceAnalysisKit";

const DOMAIN = 0x5241;
const TAG = "VERA20k-HUD";

let native: ESObject | null = null;

function module(): ESObject | null {
  if (native === null) {
    try {
      const loaded: ESObject = loadNativeModule("libvera20k_ohos.so");
      native = typeof loaded?.hudState === "function" ? loaded : (loaded?.default ?? null);
    } catch (error) {
      hilog.error(DOMAIN, TAG, "cannot reach the engine: %{public}s", String(error));
    }
  }
  return native;
}

export class HudNative {
  static ready(): void {
    module()?.hudReady();
  }

  static detach(): void {
    module()?.hudDetach();
  }

  static state(): string {
    const value: ESObject = module()?.hudState();
    return typeof value === "string" ? (value as string) : "";
  }

  static command(json: string): void {
    module()?.hudCommand(json);
  }

  /** The picker the engine asks for: 0 none, 1 a folder, 2 a ZIP (ohos/lib_main/src/import.rs). */
  static pickerRequest(): number {
    const value: ESObject = module()?.pickerRequest();
    return typeof value === "number" ? (value as number) : 0;
  }

  /** The picked folder's or ZIP's path; empty when cancelled. */
  static pickerResult(path: string): void {
    module()?.pickerResult(path);
  }

  /** The screen's top-left cutout and rounded corner, in screen pixels. */
  static displayInsets(left: number, top: number): void {
    module()?.setDisplayInsets(Math.round(left), Math.round(top));
  }

  /** Mirrors `updateCursorPosition` of the framework's default page. */
  static cursor(x: number, y: number): void {
    const m: ESObject | null = module();
    if (m !== null && typeof m.updateCursorPosition === "function") {
      m.updateCursorPosition(x, y);
    }
  }

  /**
   * A cameo: `undefined` while the engine still draws it, `null` when there
   * is none.
   */
  static picture(id: string): image.PixelMap | null | undefined {
    const value: ESObject = module()?.hudPicture(id);
    if (value === null || value === undefined) {
      return undefined;
    }
    const bytes = value as Uint8Array;
    if (bytes.length < 8) {
      return null;
    }
    const view = new DataView(bytes.buffer, bytes.byteOffset, 8);
    const width = view.getUint32(0, true);
    const height = view.getUint32(4, true);
    if (width <= 0 || height <= 0 || width * height * 4 !== bytes.length - 8) {
      return null;
    }
    const rgba = bytes.buffer.slice(bytes.byteOffset + 8, bytes.byteOffset + bytes.length);
    try {
      return image.createPixelMapSync(rgba, {
        size: { width: width, height: height },
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        alphaType: image.AlphaType.UNPREMUL,
      });
    } catch (error) {
      hilog.warn(DOMAIN, TAG, "cameo %{public}s: %{public}s", id, String(error));
      return null;
    }
  }
}
